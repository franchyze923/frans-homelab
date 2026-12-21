# workout-autocut

Edits Fran's home-gym recordings automatically: every 5 minutes a CronJob on the GPU node sweeps
`FranHomeMedia/Frans_Videos/<year>/Workouts/Raw Footage` on the NAS, cuts each new recording down
to its sets with a title per set (exercise, set number, weight), writes the clip to `Edited Clips`
and asks Plex to scan the folder.

- Code, Dockerfile and the source of this manifest: https://github.com/franchyze923/workout-autocut-k8s
  (`k8s/workout-autocut.yaml` there is the file here; change it there and copy it over).
- Image: `franchyze923/workout-autocut:<date>` on Docker Hub, built by that repo's `build.sh`.
- Secret (not in git): `kubectl -n workout-autocut create secret generic workout-autocut --from-literal=AUTOCUT_PLEX_TOKEN=...`
- Exercise names come from LM Studio on the Mac mini (192.168.40.174:1234); without it titles are date-only.
- Uses the P4 through the NVIDIA runtime without taking a time-sliced `nvidia.com/gpu` slot (all six are allocated).
