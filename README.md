# Photo Booth

A Mac photo booth app for a tethered Canon camera, with one screen for the operator and one for guests.

**Where things stand.** The code for connecting a Canon, live view, taking photos and reconnecting is written. It has been tested against a fake camera that follows Canon's manual, but **not yet with a real camera**. Without Canon's SDK installed, the app uses a *simulated camera* and says so on screen.

## Run the app on the photo booth Mac

You don't need Xcode for this. The Mac needs **macOS 14.2 or later**. Canon says cameras fail to connect on 14.0 and 14.1. To check, open the Apple menu and choose About This Mac.

1. On that Mac, sign in to GitHub and open this repository.
2. Click **Actions**, then the newest **Build Mac app** run with a green check mark.
3. Scroll down to **Artifacts** and click **PhotoBooth-app**. An *artifact* is a file that GitHub made during the build.
4. In Downloads, double-click the zip file until you see **PhotoBooth** (the app). There is a zip inside a zip, so you may need to do this twice.
5. Drag **PhotoBooth** into your **Applications** folder.
6. Double-click it. The first time, macOS will probably block it, because the app isn't registered with Apple.
7. If it's blocked, click Done or Cancel, not Move to Trash. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** next to PhotoBooth. You only do this once per version.

If there's no artifact to download, it may have expired. Click **Actions > Build Mac app > Run workflow** to make a new one.

## Set up the second screen

1. Connect the monitor or TV.
2. Open **System Settings > Displays**, click the second screen, and set **Use as** to **Extended Display**.
3. Open the app. It puts the guest view on the second screen by itself and remembers it.

## Add Canon's SDK

The app looks for Canon's SDK in one exact place:

```
~/Canon SDK/EDSDK.framework
```

`~` means your home folder, the one that contains Desktop and Documents. Do this on every Mac that will use the camera.

1. Double-click Canon's download, `EDSDK_v13.21.10_Macintosh.zip`.
2. Inside, double-click `Macintosh.dmg.zip`, then `Macintosh.dmg`. A *dmg* is a disk image: it opens like a USB stick.
3. In the window that opens, go to **EDSDK**, then **Framework**.
4. In Finder, press Shift + Command + H to open your home folder. Make a folder there called `Canon SDK`.
5. Drag `EDSDK.framework` into it.
6. Quit Photo Booth and open it again.

If macOS blocks the SDK, use **System Settings > Privacy & Security > Open Anyway**, as you did for the app.

## Test the Canon

First, set up the camera:

- Quit EOS Utility, Photos, Image Capture, Lightroom and Capture One. Only one app can use the camera at a time.
- Use a USB cable that carries data, and plug it straight into the Mac.
- Put in a memory card and a charged battery. Photos are saved to the card as well as the Mac.
- Set the camera to photo mode and JPEG, and turn off its Wi-Fi.
- If the camera's menu has a USB connection setting, choose the option for photo import or remote control.

| # | Do this | You should see |
|---|---|---|
| 1 | Turn the camera on and open the app | Connected, with your camera's name and battery level. No orange SIMULATED CAMERA label |
| 2 | Wave at the camera | Smooth live view on both screens, with little delay |
| 3 | Click **Capture** | The camera fires, the photo shows for 4 seconds, then live view returns |
| 4 | Look under **Last photo** | Pixel size matching your camera's full resolution, and the time since the click |
| 5 | Click **Open Photos Folder** | The photo, in `Pictures/PhotoBooth/Phase1/Originals` |
| 6 | Press the camera's own shutter button | That photo appears and saves too |
| 7 | Take 20 photos in a row | 20 files, none missing |
| 8 | Unplug the cable, then plug it back in | Guests see "One moment, please", then live view returns by itself |
| 9 | Turn the camera off and on | The same |
| 10 | Leave it running for 15 minutes | The camera stays awake and live view stays smooth |

If something goes wrong, write down the message at the bottom of the window, including the Canon code.

To go back to the pretend camera, choose **Camera > Use Simulated Camera**.

## Test the screens

You don't need the camera for this. Choose **Camera > Use Simulated Camera** first.

| # | Do this | You should see |
|---|---|---|
| 1 | Open the app with one screen | Your controls, plus a small Guest Screen Preview window |
| 2 | Look at the moving picture | A circle swinging smoothly, at about 30 frames per second |
| 3 | Compare the two pictures | Words read normally on your screen and backwards on the guest screen. That is the mirror effect |
| 4 | Click **Capture** several times quickly | One photo, shown for 4 seconds, then live view again |
| 5 | Click **Open Photos Folder** | One JPG for each capture |
| 6 | Connect a second screen and pick it under **Guest screen** | The guest view fills that screen, with no menu bar |
| 7 | Click **Swap Screens** | The two views trade places |
| 8 | Unplug the second screen | Your controls stay usable, and nothing covers them |
| 9 | Plug it back in | The guest view returns by itself |
| 10 | Choose **Testing > Unplug Simulated Camera** | Guests see "One moment, please". You see the real reason |
| 11 | Choose **Testing > Plug Simulated Camera Back In** | Live view returns on both screens |
| 12 | Leave it running for 15 minutes | Still about 30 frames per second |

Write down anything that looks wrong, or take a screenshot with Shift + Command + 3.

Simulated photos are saved in `Pictures/PhotoBooth/Phase1/Simulated`, away from real photographs.

## Change the code

You don't need this to run or test the app.

1. Install **Xcode 16.2**, Apple's app-building program. It needs macOS 14.5 or later. On Sonoma, get it from Apple's developer downloads page, because the App Store offers a version that is too new.
2. Double-click `PhotoBooth.xcodeproj`.
3. Press **Command + R** to run the app, or **Command + U** to run the tests.

Each time code is pushed here, GitHub builds the app and runs the tests. A green check mark means both worked.

## How the code is organized

| Folder | What it does |
|---|---|
| `PhotoBooth/App` | Starts the app and connects the pieces |
| `PhotoBooth/Camera` | The list of things any camera must do, the Canon camera and the simulated camera |
| `PhotoBooth/Booth` | Runs captures and decides what both screens show |
| `PhotoBooth/Displays` | Decides which screen belongs to the guests |
| `PhotoBooth/Screens` | The operator and guest windows |
| `PhotoBooth/Storage` | Names and saves photos without replacing any |
| `PhotoBoothTests` | Automatic checks of the rules above |

The rest of the app only knows that it has "a camera", so the screens and photo saving work the same with the Canon and the simulated one.

## Canon's SDK

The EDSDK is Canon's licensed code for controlling its cameras. **Never add it to this repository.** The app loads it from your Mac when it starts, so GitHub never needs it. `.gitignore` is set up to skip files that start with `EDSDK`.

The plan for the next milestones is in `PHASE-1-PROMPT.md`.
