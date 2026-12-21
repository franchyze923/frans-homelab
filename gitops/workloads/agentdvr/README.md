# agentdvr

Trial deployment of [Agent DVR](https://www.ispyconnect.com/) (iSpy) alongside
Frigate, to compare a traditional NVR (timeline, schedules, PTZ, optional AI)
with Frigate's detect-then-record model. Single pod, one Longhorn volume.

- **URL:** https://agentdvr.franpolignano.com (Pi-hole wildcard → gateway)
- **Storage:** `agentdvr-data` PVC (longhorn, RWO, 50 Gi): config under
  `config/`, recordings under `media/`. Set a recording retention / max size
  in Agent DVR so the trial can't fill the volume.
- **Image:** `mekayelanik/ispyagentdvr:8.4.3.0` (community multi-arch build; pinned).
- **No GPU.** Decoding is CPU ffmpeg; limits are 4 CPU / 3 Gi.

## Adding the cameras

Do **not** point Agent DVR at the Reolinks directly: they cap concurrent RTSP
clients and get flaky well before the cap. Frigate's go2rtc already restreams
both cameras (port 8554 on the `frigate` Service, no auth). In Agent DVR:
*Edit devices → + → Video Source → Network Camera*, pick **FFMPEG**, and paste:

| Camera | Live / detect (sub) | Record (main) |
|---|---|---|
| Reolink .198 | `rtsp://frigate.frigate.svc:8554/your_reolink_camera_sub` | `rtsp://frigate.frigate.svc:8554/your_reolink_camera` |
| Reolink .6 | `rtsp://frigate.frigate.svc:8554/reolink_2_sub` | `rtsp://frigate.frigate.svc:8554/reolink_2` |

Use the sub stream as the camera source and set the main stream as the
"record from" source in the camera's recording settings, or just use the sub
streams for everything while trying it out.

## Live view behind the gateway

Agent DVR prefers WebRTC for live view, which needs UDP ports that the HTTP
gateway does not carry. If live video is black, go to *Server settings →
Video* and turn WebRTC off; it falls back to MJPEG over HTTP, which works
through the HTTPRoute.

## Removing the trial

Delete `gitops/apps/agentdvr.yaml` and this directory; app-of-apps prunes the
Application and its finalizer removes the namespace (PVC included). Then drop
the `rtsp` port from the `frigate` Service if nothing else uses it.
