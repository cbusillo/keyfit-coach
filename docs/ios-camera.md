# iOS cameras: what we learned

The iPhone and iPad run the coach's camera page in Safari. Each tracks the hand
on the device and sends angles and a small preview to the Mac. Two problems
looked like coach bugs and were not, or not only.

## Black frames: remote view blocks the camera

**Cause (proven December 5, 2026):** while macOS Device Hub's remote view (or
iPhone Mirroring) controls an iPhone or iPad, iOS gives web pages a camera
that runs but delivers only black. Apple documents that the camera and
microphone are not available during iPhone Mirroring
([support.apple.com/120421](https://support.apple.com/120421)); Device Hub's
remote view behaves the same on the iPad.

**What it looks like:** `getUserMedia` succeeds, the track is `live` and not
`muted`, the video plays at 23 to 31 frames a second with its normal size and
`readyState` 4, and every pixel is exactly 0. The device's own screen is
black too.

**How it was proven:** the probe page (`/probe`, `web/js/probe.js`) opened
the camera on both devices in every way we suspected: without and with a tap,
with the coach's request, by device id, with the video off screen, with one
element reused for a second stream, and with a second request for the same
camera. Brightness was read three ways (canvas `drawImage`,
`createImageBitmap`, `VideoFrame`). All of them read 0. Ending remote view on
both devices brought live video back at once.

**Ruled out on the way:** the hand tracker (the first frame is measured
before MediaPipe loads), the coach's saved lens, zoom and camera choice (the
probe uses none of them), a Home Screen web app (both ran as plain Safari
tabs), WebKit's known muted-track bugs
([252465](https://bugs.webkit.org/show_bug.cgi?id=252465),
[179363](https://bugs.webkit.org/show_bug.cgi?id=179363); here the track is
never muted), Lockdown Mode (it disables `getUserMedia` outright) and Safari
blanking readback (the device screen was black too).

**What the camera page does:** it checks itself every second (frames per
second, brightness, muted, paused, tracker error). Black from the first frame
is reported as "camera blocked, probably by remote view or iPhone Mirroring",
on the device and on its Mac card, and the camera keeps running, so the
picture comes back by itself when remote view ends. A picture that was bright
and went black during tracking switches hand tracking to the CPU. "Running"
on the Mac means frames are arriving, not just that a stream exists.

**For the owner:** control mounted devices without remote view while their
cameras run, or end remote view before recording. The Mac card says when a
camera is blocked.

## Delay: uploads that could stall

**What happened:** the iPhone's picture and readings on the Mac ran 10 to 30
seconds behind while its camera ran at 30 frames a second.

**Defects in the code that fit it** (not caught in the act; when measured
later, both devices were under a second behind):

- The camera page sends one upload at a time and had no timeout, so one
  request stuck in the proxy chain held every later upload.
- A command from the Mac (such as Start) was carried out inside the upload,
  so the first camera start, which downloads the hand-tracking models,
  stopped all uploads for several seconds.

**What the camera page does now:** an upload that takes more than 2 seconds
is abandoned and the next one carries fresh data; readings older than the
Mac's 1.5-second matching window are dropped instead of sent; a preview goes
along only when the previous upload came back within 300 ms, at most 320
pixels on its long side; commands from the Mac run beside the uploads; and
the pose model runs every sixth frame instead of every second when a frame
takes longer than 33 ms to track. Each upload carries its stage times on the
Mac's clock (captured, tracked, sent; the Mac adds received), and each Mac
card shows the delay from camera to Mac, in amber above 300 ms.
