#!/usr/bin/env bash
# Copy one PVC's contents to another (Ceph -> Longhorn migration, Dec 2026).
#
#   migrate-pvc-to-longhorn.sh <namespace> <old-pvc> <new-pvc>
#
# Both PVCs must already exist and NOTHING may be using them (both are RWO):
# the app is scaled to 0 in Git first, and the new PVC is declared in Git.
# Runs a one-off Job (rsync -aHAX, numeric ids), then a checksum dry-run that
# must report zero differences. The old PVC is only read, never modified.
# SELinux labels are skipped: files written on the old Rocky workers carry
# them, and the Ubuntu nodes (no SELinux) refuse to set them.
set -euo pipefail
ns=$1 old=$2 new=$3
job="pvc-copy-${new}"; job=${job:0:63}

users=$(kubectl get pods -n "$ns" -o json | jq -r --arg a "$old" --arg b "$new" \
  '.items[]|select(.status.phase=="Running" or .status.phase=="Pending")
   |select([.spec.volumes[]?.persistentVolumeClaim.claimName]|any(.==$a or .==$b))|.metadata.name')
[ -z "$users" ] || { echo "still in use by: $users" >&2; exit 1; }

kubectl delete job -n "$ns" "$job" --ignore-not-found >/dev/null
kubectl apply -f - <<YAML >/dev/null
apiVersion: batch/v1
kind: Job
metadata:
  name: $job
  namespace: $ns
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 86400
  template:
    spec:
      restartPolicy: Never
      nodeSelector:
        longhorn: "true"
      containers:
        - name: copy
          image: alpine:3.22
          command: ["sh", "-ec"]
          args:
            - |
              apk add --no-cache rsync >/dev/null
              rsync -aHAX --numeric-ids --filter='-x security.selinux' --info=stats1 /src/ /dst/
              echo "--- verify (checksum dry-run; lines below = differences)"
              n=\$(rsync -aHAXnc --numeric-ids --filter='-x security.selinux' --delete --out-format='%i %n' /src/ /dst/ | tee /dev/stderr | wc -l)
              echo "differences: \$n"
              echo "src: \$(du -sx /src | cut -f1)K  \$(find /src -xdev | wc -l) entries"
              echo "dst: \$(du -sx /dst | cut -f1)K  \$(find /dst -xdev | wc -l) entries"
              [ "\$n" -eq 0 ]
          volumeMounts:
            - {name: src, mountPath: /src, readOnly: true}
            - {name: dst, mountPath: /dst}
      volumes:
        - name: src
          persistentVolumeClaim: {claimName: $old, readOnly: true}
        - name: dst
          persistentVolumeClaim: {claimName: $new}
YAML
echo "job $ns/$job started; waiting..."
until s=$(kubectl get job -n "$ns" "$job" -o jsonpath='{.status.succeeded}{.status.failed}') && [ -n "$s" ]; do sleep 5; done
kubectl logs -n "$ns" "job/$job" | tail -15
kubectl wait -n "$ns" --for=condition=complete "job/$job" --timeout=5s >/dev/null \
  && echo "COPY OK: $ns/$old -> $new" || { echo "COPY FAILED" >&2; exit 1; }
