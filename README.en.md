<p align="center">
  <a href="README.md">Português</a> · <b>English</b>
</p>

<p align="center">
  <img src="docs/images/logo.png" alt="VMS Next logo, video surveillance app for Mac" width="140">
</p>

<h1 align="center">VMS Next: video surveillance for Mac</h1>

<p align="center">
  <b>Watch live, play back recordings and get alerts from your security cameras, right on your Mac.</b><br>
  Works with Xiongmai cameras and NVRs, the ones used with iCSee and XMEye,<br>
  and with ONVIF IP cameras from other brands. Open source, no cloud.
</p>

<p align="center">
  <a href="https://github.com/wendersonrodrigues/vms-next/releases/latest"><img src="https://img.shields.io/github/v/release/wendersonrodrigues/vms-next?label=version&color=3550D8" alt="Version"></a>
  <img src="https://img.shields.io/badge/100%25-Swift-F05138?logo=swift&logoColor=white" alt="100% Swift">
  <img src="https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon-black?logo=apple&logoColor=white" alt="macOS 14+ Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/languages-Portuguese%20%C2%B7%20English-2ea44f" alt="Portuguese and English">
</p>

<p align="center">
  <a href="#screenshots">Screenshots</a> ·
  <a href="#compatible-cameras-and-nvrs">Compatibility</a> ·
  <a href="#installing-on-your-mac">Installation</a> ·
  <a href="#getting-started-see-your-cameras-on-the-mac">Getting started</a> ·
  <a href="#video-surveillance-features">Features</a> ·
  <a href="#frequently-asked-questions">FAQ</a> ·
  <a href="#roadmap">Roadmap</a> ·
  <a href="#building-from-source">Building</a>
</p>

<p align="center">
  <img src="docs/images/inicio.jpg" alt="VMS Next Home screen on the Mac in dark mode: camera thumbnails, latest person and vehicle alerts, disks and device connections" width="100%">
  <br>
  <sub>The Home screen: temperature, cameras with a current thumbnail, the latest alerts with photos, device status and disks.</sub>
</p>

**VMS Next** is native video surveillance software for the Mac. VMS stands for video management software: the program
that brings your cameras, recordings and alerts together in one place.

It is for anyone who already has security cameras or a CCTV system built on this equipment and wants to run it from a
Mac. You can watch your cameras live, find what was recorded on the memory card or the NVR, get notified when a person
or a vehicle shows up, and adjust Xiongmai devices without leaving the app.

> [!NOTE]
> **Built from scratch for the Mac.** VMS Next is written in Swift and SwiftUI, runs on Macs with Apple Silicon (arm64)
> and macOS 14 or later, and decodes video on the M chip's hardware. It talks directly to the cameras over the local
> network, with no cloud and no manufacturer SDK.

<table>
  <tr>
    <td width="25%" valign="top">
      <h3>🖥️ Every camera on one screen</h3>
      Live view, recordings and alerts in the same app. The Apple chip decodes the H.264 and H.265 video, so it stays light even with several cameras on screen.
    </td>
    <td width="25%" valign="top">
      <h3>🔒 Video stays on your network</h3>
      It goes straight from the cameras and NVRs to your Mac, never through the cloud. Passwords sit in an encrypted vault, and the AI that analyzes alerts runs only on this Mac.
    </td>
    <td width="25%" valign="top">
      <h3>🎛️ Control of camera and NVR</h3>
      Image, recording, alarms, network and more on Xiongmai devices, with search and an explanation for each setting. You only see what the camera has.
    </td>
    <td width="25%" valign="top">
      <h3>♿ Made for macOS</h3>
      Reviewed against Apple's guidelines: light and dark mode, VoiceOver, keyboard shortcuts, increased contrast, Portuguese and English.
    </td>
  </tr>
</table>

## Screenshots

The screenshots show the app in Portuguese. The whole interface is also available in English.

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/ao-vivo-mosaico.jpg" alt="Grid with eight live security camera images and the list of cameras and NVR channels on the side">
      <p align="center"><sub>The grid, with the camera list on the side and the screen layout at the top.</sub></p>
      <h3>Live cameras, your way</h3>
      <p>Watch several security cameras at once. Pick a ready-made screen layout or build your own, drag cameras onto the
      tiles and let the app rotate through screens. Dual-lens cameras become two tiles from a single video. Hover over a tile to see its name, <b>PTZ</b>, sound, photo and record; the
      PTZ control sits at the bottom of the camera list, with presets and patrol.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/gravacoes.jpg" alt="Playing back an NVR recording, with the motion and continuous timeline and the day's file list">
      <p align="center"><sub>The day's timeline, with a track for each type of recording and the Files panel on the side.</sub></p>
      <h3>Camera and NVR recordings on a timeline</h3>
      <p>Everything recorded on the camera's card or the NVR, with the whole day on a ruler from 0:00 to 24:00: <b>motion</b>, <b>alarm</b>, <b>manual</b> and <b>continuous</b>,
      each in its own color. Click a point to watch from there, use the arrows to jump to the previous or next clip of a
      type, and pick the day on a calendar. Download as MP4 or in the original format, join
      several videos into one file, or take a photo of the frame.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/configuracoes.jpg" alt="IP camera settings: image colors, night vision and exposure">
      <p align="center"><sub>Categories always on the side, with Search setting at the top.</sub></p>
      <h3>Every camera and NVR setting</h3>
      <p>On Xiongmai devices: image and night vision, exposure, on-image text, video quality, recording, photos, disk, smart detection,
      alarms, network, users and maintenance, for the camera, the NVR or each channel. Only the options the device has
      are shown.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/inicio-claro.jpg" alt="VMS Next Home screen in light mode">
      <p align="center"><sub>The same Home screen in light mode.</sub></p>
      <h3>Light, dark and accessible</h3>
      <p>Follows the Mac's theme or the one you choose, with colors that keep their contrast in both modes. Works with
      VoiceOver and the keyboard, and stays in the menu bar to notify you of alerts even with the window closed.</p>
    </td>
  </tr>
</table>

## Compatible cameras and NVRs

| Device | With VMS Next |
|---|---|
| **Xiongmai cameras and NVRs**, the ones used with iCSee and XMEye | Live view, recordings from the card and the NVR, alerts, photos, recording on the Mac, PTZ on cameras that have it, and the settings screens for each device |
| **ONVIF IP cameras from other brands** | Live view in HD and SD, photos and recording on the Mac. PTZ and alerts on cameras that support them. Recordings appear on the timeline when the camera records to a Xiongmai NVR added to the app |
| **Not supported** | NVRs and DVRs from other brands, and Intel Macs |

Features vary from model to model, and the app shows only what the device reports having. The names iCSee and XMEye are
here only to help you recognize the equipment: VMS Next is an independent project.

## Installing on your Mac

1. Download **`VMS-Next-<version>.dmg`** from the [Releases](https://github.com/wendersonrodrigues/vms-next/releases/latest) page and open the file.
2. In the window that opens, **drag VMS Next to the Applications folder** (the arrow shows the way; the folder is labeled "Aplicativos"). You can then eject "VMS Next" in the Finder sidebar. There is also a `.zip` if you prefer.
3. **First launch:** the app is not signed by Apple yet, so macOS warns that the developer is unidentified. **Right-click** the app → **Open** → **Open**. If macOS does not offer that option, go to **System Settings → Privacy & Security** and click **Open Anyway**. You only need to do this once.
4. Allow access to the **Local Network** when macOS asks: that is how the app talks to the cameras.
5. Create your **VMS Next login** (a username and password just for this app). It protects the vault that holds the camera passwords.

## Getting started: see your cameras on the Mac

1. **Add cameras and NVRs:** go to **Devices → Search the network**. The Xiongmai cameras and NVRs on your network appear; click **Add…**, check the name and enter the **device's username and password** (the same ones used in iCSee/XMEye). IP cameras from other brands that speak **ONVIF** also show up in the search (or under **Add → Camera from another brand (ONVIF)**). You can also add one by IP with **+ → New camera**.
2. **Watch live:** click **Live** (⌘2). Choose the screen layout at the top of the window and drag cameras from the list onto the tiles. Hover over a tile to see the camera name and the buttons: **PTZ** (on cameras that have it), sound, photo, record on the Mac and **open in single view** (double-clicking also opens it).
3. **Dual camera** (two images, one above the other): right-click → **Split in two (virtual split)**.
4. **Camera or NVR recordings:** click **Recordings** and choose the camera in the list. The timeline shows the day; click a point to watch from there and use the date to choose another day (the calendar marks the days with recordings). **Download** saves straight to the folder set in Preferences, as MP4 or the original (**⋯ → Download format** menu). For a camera with no card that records to the NVR: **Edit camera → Recordings → NVR**.
5. **Alerts:** in **Events → Alert settings**, choose which types notify you and play a sound, and whether the **AI on the Mac** analyzes the photo of each alert. **View recording** on each alert opens the recording with the playhead at that time.
6. **Set up a camera:** hover over the name of the camera or NVR in the list and click the **Settings** button, next to **⋯**. Only the options the device has are shown.
7. **Preferences (⌘,):** photo and download folders, recording on the Mac, theme and background.

### Troubleshooting

- **"Password not set" or the camera won't connect:** right-click the camera → **Edit…** and check the username and password. After a wrong password, the app waits for you to fix it before trying again, so the camera doesn't lock the user out.
- **The NVR refuses the login:** in the NVR's network menu, set **network encryption** to **"Remote login requires encryption"** (the wording may vary by model).
- **The network search finds nothing:** the Mac must be on the same network as the cameras, and VMS Next needs the **Local Network** permission (System Settings → Privacy & Security → Local Network).
- **Watching your cameras away from home:** VMS Next connects by IP. Use a VPN to your network (for example Tailscale, or WireGuard on the router).
- **A camera's recordings are on the NVR:** in **Edit camera → Recordings**, choose **NVR** (or **Memory card and NVR**) and the NVR channel that shows that camera. For ONVIF cameras, just choose the NVR channel.
- **I changed the cameras on the NVR itself:** right-click the NVR → **Sync channels with NVR…** (or do it in Devices). The app shows what will be added, removed and renamed before applying.
- **A camera that doesn't send alerts** (like many ONVIF ones): in **Events**, keep **Detect motion on the Mac** turned on.
- **Moving to another Mac:** the **+** next to the search → **Export cameras…** and, on the other Mac, **Import cameras…**. Passwords are not included in the file.

## Video surveillance features

Everything VMS Next does today to help you keep an eye on your cameras from the Mac, screen by screen.

### Menu and camera list
- **Side menu** with line icons on every screen. Each camera's **Settings** open from the button next to its name in the list; the app's **Preferences**, from the gear in the right corner at the top of the window. Clicking the logo shows the version.
- **Back** (⌘[) and **Forward** (⌘]) between screens, next to the window buttons.
- **⌃⌘S** hides and shows just the camera list; the choice is kept when you change screens.
- **Search** in the list (ignores accents; Esc clears it), with the **Cameras** and **Recorders** sections. The **+** is next to the search.
- A **dot** on each camera and channel: green (connected), red (recording on the Mac) or gray (no response or not checked yet). Hover to see the **⋯** menu, the same as right-clicking.
- **Devices**, at the bottom of the list, shows how many are connected and opens the Devices screen.

### Home
- A dashboard with your city's **temperature**, the **cameras** with a thumbnail updated every minute, the **latest alerts** with photos, the **status** of the devices and the **storage** of each disk, with its source (NVR hard drive or camera card) and the recording type (loops, or stops when full). Thumbnails are kept only in the app's memory; nothing is written to disk. A split camera appears as two tiles, as in the list.
- **Connection of each device** (connected, no connection and why) with shortcuts to live view and settings.

### Live
- **Screen layouts**: Auto (all cameras at the best size), 1, 4, 1 large + 5, 1 large + 7, 9 and 16, at the top of the window. Only the chosen one shows; the others open on hover and are also in the Grid menu.
- **Drag and drop** cameras from the list onto the tiles; each layout remembers the positions.
- **Custom layouts**: a grid of up to 6 × 6 with merged tiles.
- **Screen rotation**: cycles through the chosen screens on its own, with adjustable timing.
- **Virtual split** for dual cameras: one image becomes two tiles (top and bottom) from a single camera video, with their own names and the official name always alongside; sound is available on both halves.
- Clean image: the **camera name** and the buttons appear when you hover over the tile: **PTZ**, **sound**, **photo**, **record on the Mac** and **open in single view**. On a small tile, the ones that don't fit are in the right-click menu.
- **Digital zoom** on each tile and in single view: **mouse wheel** aimed at the pointer, buttons, trackpad pinch and drag.
- **Single view** with the same bar as Recordings: **sound**, **HD/SD**, **talk through the camera** (the Mac's microphone on the camera's speaker), **record on the Mac**, **photo**, **PTZ**, recordings and camera settings.
- **Split camera** in single view: the original image, or the two lenses side by side, stacked or one in the corner, each with its own zoom. The choice is separate from the one in Recordings.
- **Full screen** (**F**) for the grid, including while rotating, or for a single camera; **Esc** exits.
- **PTZ** at the bottom of the camera list, one camera at a time: 8 directions, optical zoom, iris, focus, step, **presets** and **patrol** (with an editing window), chosen from a list. Invert left/right and up/down per camera. The button only appears on cameras with PTZ (automatic, or set in Edit camera).
- G.711 **audio** from the cameras, one sound at a time.
- Camera list you can **reorder** by dragging; an NVR is a group with its channels, which can be **synced** with what is set up on the NVR.
- **ONVIF cameras** (other brands): live view, HD/SD, photo, recording on the Mac and **PTZ**, including cameras that only accept PTZ the way NVRs send it (such as Yoosee).
- **A layout per grid**: all cameras and each NVR remember the layout chosen for them.
- H.264 and H.265 video over RTSP or the Xiongmai protocol, with automatic reconnection.

### Column mode
- The cameras are stacked in a **narrow column on the side of the screen**, on top of other apps, showing just the images (light SD video); the pin keeps the column in front or not, and the gear chooses which cameras to show.
- Clicking a camera in the column opens it **large next to it**, with zoom, sound, talk, HD/SD, photo, record on the Mac and PTZ; click again, X or Esc to close.
- On the thumbnails: **mouse wheel zoom** and, on hover, an SD badge and a **sound button**.
- Switch modes by resizing the window (narrow it until the notice appears; widen the column to return to the full app) or with **⌥⌘K**, in Grid › Column mode.

### Recordings
- The camera comes from the list on the side, and the day's search is automatic.
- **Timeline** from 0:00 to 24:00 with a track per type (alarm, motion, manual and continuous), the time on hover and click to watch. In a clip that isn't on the Mac yet, the first click plays it from the start and the second goes to the point you clicked; clicking a track plays that type, and the track that isn't playing is dimmed.
- **Timeline zoom** with the mouse wheel or at 24 h, 6 h, 1 h and 15 min; to move through the day, drag the timeline, use **‹ ›** or the day overview. On an NVR with many channels, the wheel scrolls the list when it is over them; use ⌘ with the wheel, or the ruler, to zoom.
- **Previous and next** follow the type being played; click a track name (Motion, for example) to move through another type.
- Date bar with **‹ ›** day by day, a **calendar** that marks the days with recordings and the days with downloaded videos, **Today** and the **Files** panel next to the video.
- **Tags** on videos: create, search and remove; clicking a tag lists the videos that have it, from any day. Tagged clips get a mark on the timeline.
- **Recording source** per camera: card, NVR or both (**NVR | Card** switch); ONVIF cameras recorded on the NVR are searched on its channel.
- **Main or extra** video, **photo** search, **timeline zoom** and **download again** for anything incomplete. With the NVR selected in the list, one row per channel.
- Coming from an alert, a **red mark** at its time and the playhead already in place.
- Playback with pause, 10 s jumps, **frame by frame**, a time bar with the **buffer** (how much of the video has arrived), speed from ½× to 8×, sound and **full screen**; the controls adapt to narrow windows.
- **Typed time**: enter 14:32 and press Return to go straight to it. If there is no recording there, the next clip plays and the app tells you.
- **Split camera**: the original image, or the two lenses side by side, stacked or one in the corner, each with its own zoom. If you choose a lens in the list, only that one appears.
- On-screen **image adjustment** only: brightness, contrast, sharpness and saturation, with **Reset**. The photo and the downloaded video don't change.
- **Download as MP4 or the original** straight to the folder set in Preferences, with camera, day, time and type in the name. **MP4** opens in any program (video not recompressed, audio in AAC); the **original** is the file as the device sends it (.h264 or .h265), and it plays in the app too.
- **Join into 1 file**: choose two or more videos and make a single one, in time order. If one of them doesn't arrive, nothing comes out half done.
- **Digital zoom** and **photo of the frame**, whole or just the enlarged part.
- **One clip after another**: when a clip ends, the next one plays on its own, at the same speed and with the same sound; across a gap with no recording, a notice offers to **continue** at the next clip or the next day.
- **Files panel** next to the video, with a cover for each video, a filter by type and the download queue. A disk marks what is already on the Mac, with the format next to it, and a cloud marks what is only on the device. In **Expand**, a table to select several and download them at once.
- **Queued downloads**, one at a time per device, with place in the queue, percentage, speed and time left. **▶** plays the finished file in the app, and the magnifier shows it in Finder. If the connection drops, the app retries on its own and **resumes where it stopped**. **Downloaded** shows only what is already on the Mac, even with the device turned off; a download that stops midway is reported and doesn't become a truncated file.
- **Tag at the exact second**: the tag also marks the point in the video, and the mark on the timeline plays from there.
- **Watched videos** are kept until the next time the app opens, up to the limit chosen in Preferences; watching again doesn't fetch them from the device.
- **Preview** when hovering over the timeline and the time bar, using only what is already on the Mac.
- **Create thumbnails**: saves the first frame of each of the day's videos on the Mac, one at a time, starting with alarms and motion. Only when you click; it waits if you open a video or download from the same device, and it can be stopped. **Measure thumbnails…**, in the **⋯** menu, shows how long the device takes.

### Recording on the Mac
- A **Record on the Mac** button on each camera: saves the main video as MP4 on the Mac's disk.
- **Automatic recording** on a schedule, for all cameras or only the chosen ones.
- Files of 5 to 120 minutes, reserved free space and, when the disk is full, stop or delete the oldest.

### Events
- Alerts from the cameras and the NVR, **kept on the Mac** between launches, like an alarm manager.
- **AI on the Mac** (macOS Vision, with no internet and no model to download): before notifying you, the app takes a photo from the camera and looks for **people, faces, vehicles, dogs and cats** and license plates; the alert says what appeared ("Person", "Vehicle · car") and the notification includes the photo.
- Automatic **severity** (high, medium, low), which you can change by hand; motion with nothing in the photo becomes a **likely false alarm** (it can stay in the history only).
- **ONVIF alerts** (motion, person, camera covered) and **motion detection on the Mac** for cameras that don't send alerts, with adjustable sensitivity.
- **Enlarged alert photo** with arrows to move between alerts and **Save Photo…**.
- On each alert: **View recording** (with the playhead at the alert's time), **live view**, **note** and **snooze** (15 min to until tomorrow, for one type or all of the camera's alerts).
- Filters by severity, without likely false alarms and only those with a note; the end of the alarm becomes its duration.
- **macOS notifications** and **sound on the Mac** per alert type (system sounds or your own file).
- **Repeated alerts merged** when the same camera reports both directly and through the NVR.
- **Log**: what happened in the app (sign-ins, changed settings, restarts, photos, downloads) and the log stored on each device, with filters by date and type and CSV export.
- **Alert panel** next to the list (below it in a narrow window). The **arrow keys** move through the list.
- **Filter by the camera list**: choose a camera to see only its alerts. The camera and the NVR channel linked to it count as one. An **×** shows all of them again.
- Alerts grouped by **time of day** (this morning, yesterday and so on).
- The **count of new alerts** is in the side menu, on Events.

### Devices
- **Search the network**: finds Xiongmai cameras and NVRs on the local network, with IP, MAC and CloudID, and **ONVIF** cameras from other brands.
- A list of the added devices, with edit, settings and **Sync channels…** on NVRs.
- **Import and export** the camera list to another Mac (without passwords).
- Saved password can be shown in the editor (eye button).
- **Table** with name, type, IP address, status and **Records to** (memory card, NVR, both, NVR hard drive or no card). In a narrow window, type and location move below the name, and each row's buttons become a **⋯** menu.
- **Search the network** and **Add** are in the window's toolbar.

### Settings (camera)
Settings built into the window, for the camera, the NVR or the channel chosen in the list. The categories are always next to the device list, with **Search setting** at the top, and the screen stays the same when you change cameras. Short settings sit side by side and follow the width of the window. In a narrow window (under 980 points), the device list collapses and its button brings it back in place of the categories. Only the screens and options the device reports having are shown (`SystemFunction`, `EncodeCapability` and other capabilities). Each screen shows just the settings: the explanation is in the **ⓘ** next to each one.

- **Image and night vision**: brightness, contrast, saturation, hue, mirror, flip, backlight, anti-flicker and the night vision modes (color, infrared and dual light), with a **photo from the camera itself** as the preview (colors and mirroring instantly, before saving); without a photo, an illustration of each setting.
- **Exposure and fine tuning**: exposure mode with the camera's shutter times, gain, wide dynamic range (WDR), noise, style and IR filter.
- **On-image text** and privacy masks.
- **Video and audio quality**: channel selector (dual-lens cameras), compression (H.265X/H.265), resolution, quality, FPS, CBR/VBR, bitrate, keyframe interval, audio, profile and Smart Encode (H265AI), with a notice when a restart is needed.
- **Volume** of the camera's speaker and microphone, with noise reduction.
- **Recording** with a weekly schedule you paint, **Automatic photos** and **Disk / card**.
- **Alarms**: smart detection with an alert area and line and the **alert voice** (which voice, repetition and hours), **face detection**, video loss, camera blocked, vehicles, device problems (with a restart when the card fails), alarm output and **manual alarm**.
- **Cameras and channels** (NVR): each channel's camera with **+** (add a camera), gear (change the camera or its login) and **X** (remove from the NVR) on each row, search for cameras on the NVR's network, channel status and mode.
- **Device**: system and time (with time zone and time server), maintenance, users, restore defaults, **network** (interface, DHCP, DNS, TCP/HTTP/ONVIF ports, fast download and transmission policy), **Wi-Fi** (scan for networks and switch safely), network services (cloud, RTSP, IP filter, **email and FTP with a test**, **DDNS**, **UPnP**, phone notifications), **wired PTZ** (RS485) and information.
- **Diagnostics** as JSON (without passwords) on each screen, and **Capabilities…** and **Full scan…** under device information.
- **Save** only lights up when something changed; on an NVR, with **All** selected, it is always lit, because it copies the setting to every channel.
- An unsaved change isn't lost when you switch screens: a "changes not saved" notice appears at the bottom for 1 minute, with **Save now**. Invalid value: the notice says which one and doesn't offer to save.

### Accessibility and keyboard
Interface reviewed against Apple's macOS guidelines.
- Colors keep a minimum contrast in light mode too, and are strengthened with **Increase contrast**; respects **Reduce motion**.
- **VoiceOver** labels, in the app's language, on the buttons, video tiles (status and actions), PTZ, schedule and editors.
- Shortcuts: **⌘,** Preferences · **⌘1–⌘6** screens · **⌥⌘← ⌥⌘→** grid pages · **⌥⌘↑** back to the grid · **⌥⌘R** rotation · in Live, **F** (full screen) and **Esc** (exit it or go back to the grid) · in Recordings, **space**, **← →**, **, .** (frame by frame), **⇧← ⇧→** (previous and next clip), **F** (full screen), **Esc**, **T** (tags) and **⌘D** · **⌘R** reload the settings.

### Menu bar
- Latest alerts, with consecutive repeats merged into a single line.
- Icon buttons: open the app, turn alerts on and off, **muted cameras** (choose which ones to receive alerts from), options and quit.

### Preferences
One section at a time, in the list on the side: Appearance, Files, Recording on the Mac, When the app opens, Automatic capture, Alerts and Background.

- **Language**: Portuguese or English (or same as the Mac); the app restarts in the chosen language.
- Light or dark theme, or same as the Mac.
- Folders for photos, downloads and recordings, and whether to ask where to save.
- Resume where you left off, remember the login, set the cameras' clocks, quality when opening a camera.
- Automatic photo capture, how many alerts to keep and how long to keep the log.
- Background: menu bar icon, alerts with the window closed, open at login and hide from the Dock.

### Security
- Everything runs on the **local network**; nothing goes to the cloud.
- App login and camera passwords in an **encrypted vault** (AES-GCM, with a key derived from your VMS Next password), only on this Mac.
- After a rejected password, the app **doesn't retry the login** until the password is changed, so the camera doesn't lock the user out.
- Settings are written in *read, change and return* mode: fields the app doesn't know are preserved.
- Diagnostics and exports never include passwords.

## Frequently asked questions

### What is VMS Next?
It is video surveillance software (VMS) for the Mac. You can watch cameras live, play back and download recordings, get alerts and configure Xiongmai devices. It is open source, under the MIT license.

### How do I view my iCSee or XMEye cameras on a Mac?
With the Mac on the same network as the cameras, open **Devices → Search the network**, click **Add…** and enter the device's username and password. The full steps are in [Getting started](#getting-started-see-your-cameras-on-the-mac). VMS Next is not affiliated with those apps.

### Does it work with cameras from other brands?
Yes, as an ONVIF IP camera viewer: live view, photos and recording on the Mac, plus PTZ and alerts on cameras that support them. Recordings on those cameras' memory cards don't appear in the app. To keep the video, record on the Mac itself or on a Xiongmai NVR added to the app.

### Does it work with my NVR or DVR?
With Xiongmai NVRs, yes: live channels, recordings, alerts and settings. Recorders from other brands don't work. Xiongmai DVRs have not been tested. If your CCTV system mixes brands, you can add the ONVIF cameras straight to the app, without going through the recorder.

### Does it need the internet or the cloud?
Your video never goes through the cloud: it travels straight from the camera or NVR to the Mac over the local network. The AI that analyzes alerts also runs on the Mac. The temperature on the Home screen is the part that comes from an online weather service.

### Can I watch my cameras away from home?
Only through a VPN to your network, such as Tailscale or WireGuard. The app has no remote access of its own.

### What format are recordings downloaded in?
MP4, which opens in any program, or the device's original file (.h264 or .h265), which also plays in the app. You can join several videos into one file.

### Does it run on Intel Macs, Windows or iPhone?
No. VMS Next is only for Macs with Apple Silicon and macOS 14 or later.

### Why does macOS show a warning the first time I open the app?
Because the app is not signed by Apple yet. See [Installing on your Mac](#installing-on-your-mac) for how to open it. You only need to do this once.

## Roadmap

What is planned (ideas and requests are welcome in *Issues*):
- PTZ with the arrow keys and **Return** to open the selected camera in the grid.
- **Delete** to remove items in settings (masks, users, rotation steps).
- **H265+** option for smart encoding, and checking the encoding profile on more models.
- Editable **IP filter** and **daylight saving time**.
- Change a camera's IP through the NVR and **update firmware** from the app.
- More preferences (connect automatically, switch HD/SD automatically).
- **YOLOX-Tiny** (Core ML) as an AI option, to find small vehicles and count each one.
- Recognize **known people** by face and detect **sounds** (breaking glass, barking, siren) in alerts.
- Testing with more Xiongmai camera and NVR models.

## Requirements

- A Mac with **Apple Silicon**.
- **macOS 14** or later (photo of the frame: macOS 14.4).
- To build: Swift 6 (Command Line Tools or Xcode).
- NVRs with **network encryption** set to "Network login requires encryption" refuse the app; use "Remote login requires encryption".

## Translations

Portuguese is the original language: the texts in the code are the keys. English lives in
`Resources/en.lproj/Localizable.strings`. New on-screen text must go through translation: a literal directly in
`Text`, `Button`, `Label`, `.help` and similar, or `String(localized: "...")` when it goes into a variable. To list
the texts, build with `-Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc <folder>`.

This README also comes in two languages: when you change [README.md](README.md), update `README.en.md` too.

## Building from source

```bash
./scripts/bundle.sh
open "build/VMS Next.app"
```

The script builds in release mode for arm64 and assembles `build/VMS Next.app` with an ad-hoc signature, the icons, the sample images and the menu translations. On first launch, macOS asks for access to the **local network**, which is needed to talk to the cameras.

To run the tests: `swift test`.

The project is a Swift Package (`Package.swift`) and also opens directly in Xcode.

## How it works

| Layer | Folder | Responsibility |
|---|---|---|
| App | `Sources/VMSNext/App` | Main window, Home, icon side menu, Devices, preferences, theme, screen layouts and rotation |
| Streaming | `Sources/VMSNext/Streaming` | Custom RTSP client (Digest, TCP interleaved), SDP and RTP H.264/H.265 depacketization |
| Video | `Sources/VMSNext/Video` | `CMSampleBuffer`, display in `AVSampleBufferDisplayLayer`, video shared between tiles, split, zoom, photo and recording on the Mac |
| Audio | `Sources/VMSNext/Audio` | G.711 decoding and playback |
| DVRIP | `Sources/VMSNext/DVRIP` | Xiongmai protocol (port 34567): login, commands, JSON settings and network search (port 34569) |
| PTZ | `Sources/VMSNext/PTZ` | `OPPTZControl` commands, presets and patrol |
| Playback | `Sources/VMSNext/Playback` | Search (`OPFileQuery`), media connection, Xiongmai frame parser, player, MP4 or original download and video joining |
| ONVIF | `Sources/VMSNext/ONVIF` | Cameras from other brands: discovery (WS-Discovery), SOAP with WS-Security, profiles, RTSP, PTZ and events |
| Alarms | `Sources/VMSNext/Alarms` | Alerts (`GUARD` and ONVIF), motion detection on the Mac, notifications, sounds, history and log |
| Settings | `Sources/VMSNext/Settings` | Settings screens, forms built from the device's capabilities and diagnostics |
| Models | `Sources/VMSNext/Models` | Cameras (`cameras.json` in Application Support), password vault (`vault.json`) and screen layouts |

The technical notes on the protocol are in [docs/PROTOCOLO.md](docs/PROTOCOLO.md) (in Portuguese).

## Publishing a version

The version lives in a single place, `Resources/Info.plist`: the whole app (side column, Home, Help and About) reads it from there. To change it:

```bash
./scripts/set-version.sh 1.2.0          # or 1.2.0-beta.1 for a test version (published as a pre-release)
```

`release.sh` builds and assembles the app and creates the installer `build/VMS-Next-<version>.dmg` (a drag-to-Applications window, made by `make-dmg.sh`) and `build/VMS-Next-<version>.zip`, with their checksums (SHA-256), to attach to a GitHub Release. What's new in each version is in [CHANGELOG.md](CHANGELOG.md) (in Portuguese).

```bash
./scripts/release.sh
```

## Contributing

Ideas, problems and improvements are welcome through GitHub *Issues* and *Pull Requests*. To look into a new camera model, use the **Diagnostics…** button on the settings screens and **Capabilities…** under device information (neither shows passwords).

## License

[MIT](LICENSE): you can use, copy, modify and distribute it, including in commercial projects, as long as you keep the copyright notice.

## Credits

Created by **Wenderson Rodrigues**. Icons and sample images generated with Magnific. Camera protocol studied with [REA](https://github.com/morluto/rea) and Hopper.

## Disclaimer

Independent project, not affiliated with Xiongmai, iCSee, XMEye or ONVIF. Those names belong to their owners and appear here only to identify compatible devices. Made to control your own devices on the local network.
