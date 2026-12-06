# iOS cameras: remote view blanks them

The coach's cameras are an iPhone and an iPad. This note records a cause that
cost a day on December 5, 2026, so the native app does not repeat it.

## What happens

While macOS Device Hub's remote view (or iPhone Mirroring) controls an iPhone
or iPad, its camera runs but delivers only black. Apple documents that the
camera and microphone are not available during iPhone Mirroring
([support.apple.com/120421](https://support.apple.com/120421)); Device Hub's
remote view behaves the same on the iPad. Native camera apps have the same
limit as web pages.

## What it looks like

The camera opens without an error, frames arrive at the normal rate (23 to 31
a second at the time) with their normal size, the video track is live and not
muted, and every pixel is exactly 0. The device's own screen is black too.
Ending remote view brings the picture back at once.

## How it was proven

The web coach's camera probe opened the camera on both devices every way we
suspected: without and with a tap, with the coach's request, by device id,
with the video off screen, with one element reused for a second stream, and
with a second request for the same camera. It read brightness three ways
(canvas `drawImage`, `createImageBitmap`, `VideoFrame`). Every reading was 0
until remote view ended on both devices.

Ruled out on the way: the hand tracker (the first frame was measured before it
loaded), saved lens, zoom and camera choices, a Home Screen web app, WebKit's
known muted-track bugs
([252465](https://bugs.webkit.org/show_bug.cgi?id=252465),
[179363](https://bugs.webkit.org/show_bug.cgi?id=179363); here the track was
never muted), Lockdown Mode (it disables camera access outright) and readback
blanking (the device's screen was black too).

## For the native app

- Run the cameras from the Mac app, never through remote view or iPhone
  Mirroring.
- Check brightness straight from the pixel buffer. Black from the first frame
  at a normal frame rate means "camera blocked, probably by remote view or
  iPhone Mirroring"; say so and keep the camera running, because the picture
  returns by itself when remote view ends.
- "Running" means frames with a picture are arriving, not that a session
  exists.
