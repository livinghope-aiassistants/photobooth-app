# Photo Booth

A Mac photo booth app for a tethered Canon camera, with one screen for the operator and one for guests.

**Where things stand: Milestone 1 of 5.** The two screens work with a *simulated camera*, a stand-in that draws moving test pictures. The app can't talk to a real Canon yet. That is Milestone 2.

## Run the app on the photo booth Mac

You don't need Xcode for this. The Mac needs **macOS 14 (Sonoma) or later**. To check, open the Apple menu and choose About This Mac.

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

## Test checklist

You don't need the camera for any of this.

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

Needed for Milestone 2, not for the test above.

1. Install **Xcode 16.2**, Apple's app-building program. It needs macOS 14.5 or later. On Sonoma, get it from Apple's developer downloads page, because the App Store offers a version that is too new.
2. Double-click `PhotoBooth.xcodeproj`.
3. Press **Command + R** to run the app, or **Command + U** to run the tests.

Each time code is pushed here, GitHub builds the app and runs the tests. A green check mark means both worked.

## How the code is organized

| Folder | What it does |
|---|---|
| `PhotoBooth/App` | Starts the app and connects the pieces |
| `PhotoBooth/Camera` | The list of things any camera must do, and the simulated camera |
| `PhotoBooth/Booth` | Runs captures and decides what both screens show |
| `PhotoBooth/Displays` | Decides which screen belongs to the guests |
| `PhotoBooth/Screens` | The operator and guest windows |
| `PhotoBooth/Storage` | Names and saves photos without replacing any |
| `PhotoBoothTests` | Automatic checks of the rules above |

Adding the Canon means adding one new file to `Camera`. The rest of the app only knows that it has "a camera", so the screens and photo saving stay the same.

## Canon's SDK

The EDSDK is Canon's licensed code for controlling its cameras. **Never add it to this repository.** `.gitignore` is set up to skip folders that start with `EDSDK`.

The plan for the next milestones is in `PHASE-1-PROMPT.md`.
