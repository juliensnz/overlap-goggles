# overlap-goggles

**Lap times, pinned screens and 3D in DJI Goggles 3, driven from a Mac over USB.** Experiments from the author of
[OverLap](https://overlapfpv.com), an FPV lap timer.

> **Experimental, at your own risk.** It needs **rooted** goggles, which can void your warranty and, done wrong, brick
> them. Not affiliated with or endorsed by DJI. Do not write to `/system`, `/vendor` or any partition: this code only
> writes in tinkerglass's run folder.

![The lap widget at the bottom right of the goggles' view](docs/images/in-the-goggles.png)

<sub>A render of the goggles' view over a placeholder background, with a sample race.</sub>

## A desktop around you

Put several Mac windows in a ring around you and turn your head to look at them.

![Turning the head from window to window](docs/images/room-head-turn.gif)

- **Focus follows your gaze:** rest your eyes on a window and it gets the keyboard and the pointer, outlined in mint.
- **Change the room while it runs:** add, remove, reorder and resize windows (960×540 to 1920×1080).
- **Measured on the goggles:** 56–57 fps shown, 15–18 ms from drawn to shown (median).

The Mac draws the whole view for each head position. The green frame is what the goggles see at one moment (about 39°
across):

![The whole room, with the goggles' view outlined](docs/images/room-overview.png)

Start it with the Goggle Room app (`scripts/room-app.sh --open`) or from the command line:

```bash
swift run -c release goggle-osd room --window Safari --window Terminal
```

The windows are flat and both eyes get the same picture: the depth comes from them staying put as you move. For true
stereo, see `stereo` below.

<sub>Both images are made by the app's room renderer with demo windows, not captured through the goggles.</sub>

## What works

| | Command | State |
|---|---|---|
| Lap-time widget over the live FPV feed | `widget`, Goggle Room › Lap widget | Works. **Flies a sample race**: there is no live link to a lap timer yet. |
| A Mac window pinned in the room (head tracking) | `pin`, `desk` | Works |
| Several windows around you, focus follows your gaze | `room`, Goggle Room app | Works, 56–57 fps shown |
| Stereo 3D, 1280×720 per eye | `stereo` | Test patterns work. No overlay on the live feed in 3D. |
| A sim in 3D (TRYP FPV) | `scripts/tryp-stereo.sh` | **Not usable yet**, see below |

For an analog FPV feed in the goggles, see [goggles3-analog](https://github.com/juliensnz/goggles3-analog).

## The lap widget

| Lap running, with the last lap's delta | Past your best: the bar turns red |
|---|---|
| ![Widget during a lap](docs/images/widget-ahead.png) | ![Widget with a red bar](docs/images/widget-behind.png) |
| **New personal best** | **After the last lap** |
| ![New personal best card](docs/images/widget-new-pb.png) | ![Race summary card](docs/images/widget-summary.png) |

Goggle Room places the widget and warns when it would sit under DJI's own OSD (the OSD areas are an example layout):

![Goggle Room, Lap widget tab](docs/images/goggle-room-lap-widget.jpg)

## Requirements

- DJI Goggles 3 on firmware **01.00.1600** (`10.00.67.17`)
- [toolya](https://github.com/grom-labs/toolya) to enable ADB, and [tinkerglass](https://github.com/tinkerglass-org/tinkerglass)
  with its PC Display mod (tested: tinkerglass 0.1.1, PC Display 0.5.0)
- macOS 15 or later, Xcode, `adb`, and libusb:

```bash
brew install libusb pkg-config android-platform-tools
```

## Try it

```bash
swift test
```

Without goggles, a fake bridge decodes the video and writes what they would show:

```bash
swift run -c release goggle-osd fake-bridge --port 42420 --out /tmp/goggles
```

```bash
swift run goggle-osd send --laps 3 --speed 4
```

With the goggles on USB:

```bash
swift run goggle-osd doctor
```

```bash
swift run -c release goggle-osd widget --anchor bottom-right --layout extended
```

```bash
scripts/room-app.sh --open
```

`swift run goggle-osd` with no argument lists every command. Screen capture needs the Screen Recording permission,
gaze focus needs Accessibility.

## How it works

The Mac talks to tinkerglass's `pcdisplay_bridge` ([eyepiece](https://github.com/tinkerglass-org/eyepiece-pc) bridge
protocol v4) over USB bulk, or TCP through `adb forward`.

The goggles compose three planes: the radio video at the bottom, a graphics plane with per-pixel alpha in the middle,
and DJI's interface on top. The lap widget uses the middle one, so the live feed is untouched.

- A transparent pane is sent as H.264 **twice the pane's width**: colour on the left, alpha as grey on the right.
- Changing only the pane's position moves it without reopening the decoder: that is what pins it in the room, at about
  49.5 px per degree of head movement.
- DJI's interface must be at opacity 255 to fly. Without an air unit its screen is opaque and hides the pane: use
  `--gui-opacity 0` or `128` on the bench.
- Keep a full-screen stream at 60 fps or less: at 100 fps VideoToolbox picks H.264 level 5.1 for 1080p and the
  goggles' decoder stalls.
- Stereo uses the bridge's side-by-side layout (2560×720): left half to the left eye, right half to the right.

## Sims in stereo

TRYP FPV (Unreal Engine) renders both eyes with `-emulatestereo`, and the stream reaches both eyes, but the two views
don't fuse well: the eye separation scale is unclear, some effects break the second view, and the HUD is drawn once
across both. `scripts/tryp-stereo.sh` is where the experiment stands.

## Credits and licence

Built on the work of [tinkerglass and eyepiece](https://github.com/tinkerglass-org) (bridge, protocol and test
vectors) and [toolya](https://github.com/grom-labs/toolya). USB through [libusb](https://libusb.info) (LGPL-2.1).

[AGPL-3.0](LICENSE).
