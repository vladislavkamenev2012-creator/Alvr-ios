# Alvr-ios

## One-cable USB connection (Windows)

This forwards ALVR's control and media TCP ports over Apple's USB device
connection. The ALVR client may still send discovery broadcasts on available
network interfaces, but the stream is routed through the USB tunnel.

1. Install Apple Devices or iTunes on Windows so the Apple Mobile Device USB
   driver is available. Connect the iPhone by USB and tap **Trust** on the
   iPhone.
2. Install a Windows build of `iproxy.exe` from libimobiledevice and add its
   tools directory to `PATH`.
3. Run `scripts/windows-usb-bridge.ps1` in PowerShell and leave its window
   open. If more than one iPhone is connected, pass its UDID:
   `.\scripts\windows-usb-bridge.ps1 -DeviceId <UDID>`.
4. In ALVR Dashboard → Devices, add a trusted client with manual IP
   `127.0.0.1`. Do not enable the separate **Wired Connection** switch; that
   option uses ADB and is Android-specific.
5. In the iOS app, select **USB-кабель**, then press **Старт**.

ALVR treats a loopback client address as wired and negotiates TCP streaming,
while `iproxy` forwards control port 9943 and stream port 9944 to the iPhone.
This path has not yet been validated on physical iPhone/Windows hardware. If
the PC already has a service bound to TCP port 9943 or 9944, the port forward
will fail; stop that service before running the bridge.

Head pose uses ARKit world tracking for 6DoF. The iPhone's rear camera must
remain uncovered and see a textured, lit environment. Camera frames are used
locally for tracking and are not sent to the streamer or recorded by the app.
The app starts with a default eye height of 1.65 m above the floor; adjust
**Высота глаз от пола** in settings to match your standing or seated setup.
Optional hand tracking uses Vision to detect both hands in the camera image,
then sends ALVR's 26-joint hand skeletons. LiDAR-equipped iPhones use ARKit
scene depth; other models estimate depth from apparent hand size. In the
ALVR dashboard, enable hand tracking/gestures under **Headset → Controllers**.
Keep both hands in front of the headset camera and well lit. This is camera-
based tracking, not native controller tracking; occlusion and estimated depth
can affect accuracy.