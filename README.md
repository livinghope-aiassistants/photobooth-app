# OnThree

A Mac photo booth app for a tethered Canon camera, with one screen for the operator and one for guests.

**Where things stand.** It works with a real Canon EOS R6 and a real second screen. Without Canon's SDK installed, the app uses a *simulated camera* and says so on screen.

The booth can run a group by itself: a guest starts it, it takes the photos, and they save in that event's folder. Then it prints them, with your own border design if you choose one. Printing has been tested with a pretend printer, but **not yet with a real one**. Making borders with ChatGPT has been tested with a stand-in for OpenAI's service, but **not yet with a real key**.

## Run the app on the photo booth Mac

You don't need Xcode for this. The Mac needs **macOS 14.2 or later**. Canon says cameras fail to connect on 14.0 and 14.1. To check, open the Apple menu and choose About This Mac.

1. On that Mac, open this repository's [newest version](https://github.com/livinghope-aiassistants/photobooth-app/releases/latest).
2. Under **Assets**, click **PhotoBooth-app.zip**. You don't need to sign in.
3. Ignore the two **Source code** files. Those are the recipe, not the app.
4. In Downloads, double-click the zip file until you see **PhotoBooth** (the app). It takes its new name, OnThree, the first time you open it from Applications.
5. Drag **PhotoBooth** into your **Applications** folder.
6. Double-click it. The first time, macOS will probably block it, because the app isn't registered with Apple.
7. If it's blocked, click Done or Cancel, not Move to Trash. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** next to PhotoBooth. You only do this once per version.

## Update the app

You only download by hand once. After that, the app checks GitHub when it opens and every 6 hours. When there's a newer version, **Update Available** appears at the top of the main window.

1. Click it, read what's new, and click **Install and Reopen**.
2. The app downloads the new version, checks it, swaps itself and opens again.

You can also check yourself in **Settings > Updates**.

- It never installs anything without your click, so nothing changes in the middle of an event. Update at least a day before an event, then run a test group.
- Photos, sessions, borders and settings aren't touched. macOS may ask once for permission to use your saved OpenAI key.
- The version you had before is kept in `~/Library/Application Support/Photo Booth/Previous version`.
- If macOS stops the update, turn on OnThree in **System Settings > Privacy & Security > App Management**, then try again.

Anyone who can change this repository's main branch can send code to every booth Mac. Use two-step sign-in on GitHub, and be careful who you add.

## Set up the second screen

1. Connect the monitor or TV.
2. Open **System Settings > Displays**, click the second screen, and set **Use as** to **Extended Display**.
3. Open the app. It puts the guest view on the second screen by itself and remembers it.

If the guest screen is a touchscreen, macOS also needs the screen maker's Mac touch driver. Without it, taps may do nothing or land on the wrong screen.

## Set up the printer

1. Add the printer in **System Settings > Printers & Scanners**, with the software from its maker if it needs any.
2. In the app, click **Settings**, then **Printer**, then **Printer Setup**. The normal Mac print window opens. Choose the printer, 4 x 6 paper and **borderless** if it's offered, then click **Use These Settings**. The app remembers all of it, so no window appears during an event.
3. Click **Print Test Page**. It prints your real layout with test pictures.

### Photo strips

Strips print two at a time, side by side on one 4 x 6 sheet. So the smallest number is 2 strips, and the count always goes up in twos.

Many photo booth printers can cut the sheet down the middle by themselves. On DNP printers this is called the *2 inch cut*. To use it:

1. Leave the cut **off** in **Printer Setup**. If it's on there, 4 x 6 prints get cut in half too.
2. Click **Strip Setup** in the same tab, and turn the cut **on** there. The app uses those settings only for strips.

If your printer can't cut, print them the same way and cut down the middle.

### Check the edges

Check the test page's edges. Borderless printers enlarge the picture a little and lose a thin strip around the outside, so keep important parts of a border away from the edge.

On bigger paper, such as Letter, the 4 x 6 page prints at its true size in the middle, ready to cut out.

## Add a border

Click **Settings > Borders > Add Border**, or choose **Add Border...** in the border menu on the main window. Pick one or more pictures. Each goes into your border library, and the last one is used for this session right away.

- To switch, pick another border from the menu on the main window. **No border** goes back to the plain layout.
- The library is the folder `Pictures/Photo Booth/Borders`. Every event can use it.
- Each session keeps its own copy as `Border.png`, so changing the library never changes an old event.

### Pictures that already have photo spots

A border is a PNG with see-through areas where the photos go. PNG files can store how solid each dot is, which is called *alpha* or transparency. The app finds the see-through areas by itself. You can have 1 to 8, in any shape, and decorations can poke into them. They fill in reading order: top to bottom, then left to right.

To design your own, start from a file in the `Border templates` folder, or make a page in one of these sizes:

| Print | Size in pixels |
|---|---|
| Sideways 4 x 6 | 1800 x 1200 |
| Upright 4 x 6 | 1200 x 1800 |
| Photo strip, printed two to a sheet | 600 x 1800 |

### Any other picture

If the picture has no see-through areas, the app asks where the photos should go. It fits the picture to the page and cuts the spots out. Your original file doesn't change.

## Make a border with ChatGPT

Click **Settings > Borders > Make One with ChatGPT**. Choose the photo spots, describe how it should look, and type any words it should say. The app adds the rest of the *prompt*, the instructions an AI model gets: the page size, the exact place of every photo and what to keep clear.

There are two ways to make it:

| | Make Border | Use ChatGPT Website |
|---|---|---|
| What you need | An OpenAI API key, saved in **Settings > ChatGPT** | Your normal ChatGPT account |
| What it costs | OpenAI charges per picture, separately from ChatGPT Plus | Included in your ChatGPT plan's limits |
| What you do | Wait a minute or two | Paste the prompt, drag in the layout guide, save the picture, click **Add Border** |

Either way, the app cuts the photo spots itself instead of trusting the AI to put them in the right place. So every border fits exactly.

- Check the spelling before you keep a border. AI pictures sometimes get letters wrong.
- Only your description and a blank layout guide are sent. Guests' photos never are.
- An *API key* works like a password for one program. The app keeps it in the Mac's Keychain, never in a file or on GitHub. Set a spending limit in OpenAI's billing settings.
- The model's name is in `ImageService.swift`. If OpenAI retires it, change it there.

## What guests see

While guests pose, everything the border will hide is solid gray, with a white line where it starts. If you can see yourself inside the line, you're in the print.

Without a border, the app uses a plain layout with the event's name and date: one large photo, a strip of 3, or a page of 4.

## Run an event

1. Click **New Session** and type the event's name. Guests see this name on their screen.
2. In the **Each group** panel on the right, choose how many photos each group gets and how long the countdown is.
3. In the same panel, choose how many prints each group normally gets, or **Don't print**. One sheet is the least: 1 print, or 2 strips.
4. Leave **Guests can start it themselves** ticked if nobody is running the booth. Untick it if a helper will click **Start Photos** for each group.

Guests start a group by tapping the guest screen. The space bar starts one too, which is what many USB buttons and presenter remotes send.

**For a big group:** click the arrows next to **This group** at the bottom left, before or while their photos are taken. They all print by themselves at the end, and the next group goes back to the usual number.

What happens next, without any help:

1. Guests get a few seconds to pose, then a countdown, then the camera fires.
2. Each photo shows for 4 seconds, unless you change that. Guests can tap **Take it again** once per photo.
3. After the last photo, the page is made, saved and printed. Guests see it and can tap for another print, or 2 more strips, up to 3 times.
4. After 12 seconds, or a tap, the booth is ready for the next group.

**To change those times:** open **Settings > Guest Screen**. After each photo, and after each group, choose either:

- **Wait for a tap:** the picture stays up until a guest taps **Next photo** or **Next group**. The space bar or a USB button works too. This suits a booth with a helper.
- **Move on after** a time you pick. This is safer with nobody around, because a group that walks away doesn't hold up the line.

If something goes wrong:

- **A photo fails:** the booth tries again with a new countdown. After 3 failed tries it pauses itself and shows you why. Fix the problem, then click **Resume Booth**.
- **The camera disconnects:** guests see "One moment, please". When the camera is back within a minute, the group carries on with a full new countdown. After longer than that, it starts fresh.
- **The printer runs out of paper:** guests see "Ask a team member for your print", and you see what's wrong. The Mac keeps the prints in line and sends them once it's fixed.
- **You need to step in:** **Pause Booth** stops everything. **Start Over** ends the group and keeps its photos. **Print Last Again** prints the last page again, as many times as you choose.

### The photo backlog

Click **Photo Backlog** to see every group from this session. The booth keeps running while it's open.

- Click a group to see its page and each photo. Print any of them, up to 10 sheets.
- Tick several groups, then click **Print Ticked**. It asks first if that's more than 10 sheets.
- Type a group number to find it, or show only **Not printed yet**, **OK to post**, **Said no** or **Not asked yet**.
- Change what a group said about sharing their photos. See below.
- For an earlier event, pick it from the **Session** menu first.

"Printed" means the Mac accepted the print. The app can't see whether the paper came out.

### Asking to share the photos

Ask each group: **"Are you OK if we use these photos for social media or advertising?"** Then click **Yes** or **No** below the live picture. The words are on the screen, so a volunteer doesn't have to remember them.

- The newest group and the one before it both have buttons, so you can still answer after the next group starts.
- **Yes** means everyone in the photos agreed, with a parent answering for a child. If one person says no, click **No**.
- If nobody asked, leave both alone. The backlog lists those groups as **Not asked yet**. Treat them like a no.
- You can change an answer at any time, here or in the backlog.

Each answer is kept in three places:

- **Inside each photo**, as a keyword: `OK to post` or `Do not post`. Photos, Lightroom and Spotlight can search keywords. The picture itself isn't changed. RAW files can't hold the label.
- **In `Sharing answers.csv`**, with the time. Changed answers stay in the list, and the last one counts.
- **In the `OK to post` folder**, which holds copies of only the groups that said yes.

Posting sites often remove keywords from pictures you upload, so check before you post, not after. This is a record of what people told you, not a signed release.

### Where the photos go

```
Pictures/Photo Booth/2026-12-26 Spring Banquet/
    Single photos/   Group 001 photo 1.JPG, Group 001 photo 2.JPG ...
    Layouts/         Group 001 layout.JPG, the finished page
    OK to post/      copies of the pictures from groups that said yes
    Sharing answers.csv   what each group said, and when
    Print log.csv    one line for each print, which opens in Excel or Numbers
    Border.png       this session's border, if it has one
    Retakes/         the first try, when a guest took a photo again
```

- The app never deletes or replaces a photo.
- Photos you take with **Capture** or the camera's own button are saved in the same place, with names that start with `Extra`.
- Photos from the simulated camera go in `Pictures/Photo Booth Simulated` instead.
- To go back to an earlier event, pick it from the **Session** menu. New groups carry on from its last number.
- If you close the app during an event, it reopens the same session for the next 12 hours. After that it opens one called "Test photos", so click **New Session** before each event.

## Add Canon's SDK

1. In the app, click **Settings**, then **Camera**, then **Choose Canon SDK**.
2. Choose the zip file you got from Canon, `EDSDK_v13.21.10_Macintosh.zip`. You don't need to open it first.

The app opens it, takes the one piece it needs and switches to the Canon. The disk image, the `EDSDK` folder or `EDSDK.framework` work too. Do this once on every Mac that will use the camera.

The app keeps its copy in `~/Library/Application Support/Photo Booth/Canon SDK`, where updates don't touch it. A copy in a `Canon SDK` folder in your home folder still works.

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
| 1 | Turn the camera on and open the app | Connected, with your camera's name and battery level. A green dot beside it. Orange means the simulated camera |
| 2 | Click **Start Photos** and wave at the camera | Smooth live view on both screens, with little delay |
| 3 | Let the group finish | The camera fires after each countdown, without anyone touching it |
| 4 | Look under **Last photo** | Pixel size matching your camera's full resolution, and the time since the shutter was told to fire |
| 5 | Click **Open Folder** | The photos, named by group |
| 6 | Press the camera's own shutter button | That photo appears and saves too |
| 7 | Run 7 groups of 3 in a row | 21 files, none missing |
| 8 | Unplug the cable during a countdown, then plug it back in | Guests see "One moment, please", then the group carries on with a new countdown |
| 9 | Turn the camera off and on during a group | The same |
| 10 | Leave it running for 15 minutes | The camera stays awake and live view stays smooth |

If something goes wrong, write down the message at the bottom of the window, including the Canon code.

To go back to the pretend camera, choose **Camera > Use Simulated Camera**.

## Test the screens

You don't need the camera for this. Choose **Camera > Use Simulated Camera** first.

| # | Do this | You should see |
|---|---|---|
| 1 | Open the app with one screen | Your controls, plus a small Guest Screen Preview window |
| 2 | Look at the moving picture | A family waving smoothly, at about 30 frames per second |
| 3 | Tap or click the guest screen, then compare the two pictures | A group starts. Words read normally on your screen and backwards on the guest screen. That is the mirror effect |
| 4 | Let the group finish without touching anything | 3 countdowns, 3 photos, then the finished strip, then the welcome screen |
| 5 | Click **Open Folder** | Group 001 photo 1, 2 and 3 |
| 6 | Connect a second screen and pick it under **Guest screen** | The guest view fills that screen, with no menu bar |
| 7 | Click **Swap Screens** | The two views trade places |
| 8 | Unplug the second screen | Your controls stay usable, and nothing covers them |
| 9 | Plug it back in | The guest view returns by itself |
| 10 | Choose **Testing > Unplug Simulated Camera** | Guests see "One moment, please". You see the real reason |
| 11 | Choose **Testing > Plug Simulated Camera Back In** | Live view returns on both screens |
| 12 | Start a group and tap **Take it again** on one photo | A new countdown. Both tries are kept, the first one in `Retakes` |
| 13 | Click **New Session** and type a name | The name on the guest screen, and a new folder with today's date |
| 14 | Click **Pause Booth** during a countdown, then **Resume Booth** | Guests see "One moment, please", then get a full new countdown |
| 15 | Click **Settings > Add Border**, choose `Border templates/Upright 4x6 - 2 photos.png` and start a group | Gray at the sides with a white line, 2 photos, then a page with the gray border |
| 16 | Add an ordinary photo or drawing as a border | A question about where the photos go, then a border with those spots cut out |
| 17 | Click **Yes** for one group and **No** for another. In Finder, select a photo and choose **File > Get Info** | Copies of only the first group in `OK to post`, and the keyword in each photo |
| 18 | Make a border with ChatGPT, either way | Your design with the photo spots in the right place |
| 19 | Leave it running for 15 minutes | Still about 30 frames per second |

Write down anything that looks wrong, or take a screenshot with Shift + Command + 3.

Simulated photos are saved in `Pictures/Photo Booth Simulated`, away from real photographs.

## Test the printer

| # | Do this | You should see |
|---|---|---|
| 1 | Click **Settings > Printer > Printer Setup** and choose your printer | Its name under the print count |
| 2 | Click **Print Test Page** | One page, with nothing important cut off |
| 3 | Run a group | One print, with nobody touching anything |
| 4 | Stand half behind the white line in a photo | The same half of you missing from the print |
| 5 | Tap the button for more prints 3 times | 3 more prints, then the button goes away |
| 6 | Take the paper out and run a group | "Ask a team member for your print", and a message on your screen |
| 7 | Put the paper back | The waiting print comes out |
| 8 | Raise **This group** to 3 sheets, then run two groups | 3 sheets for the first group, the usual number for the second |
| 9 | If your printer cuts strips, print a strip and then a single photo from the backlog | The strip sheet is cut in two, and the photo is not |
| 10 | Print one page and one single photo from **Photo Backlog** | Both prints, and "Printed" counts that go up |

Not every printer tells the Mac when it's out of paper. If step 6 shows no message, write down the printer's model.

## How it looks

The guest screen and the plain print use Living Hope's teal, grey and ivory, square corners, and the Montserrat and DM Sans fonts. All of that lives in `PhotoBooth/Screens/Brand.swift`, so one change there changes every guest screen. The Living Hope name and logo aren't shown, so the booth also suits weddings.

The app was called Photo Booth while it was being built. The code, the download and the folders on your Mac keep that name, so nothing you already have needs to move.

The icon has two versions. Four faces blur together at the tiniest sizes, so those show two. Both are in `PhotoBooth/Assets.xcassets`.

The fonts are in `PhotoBooth/Fonts` with their licenses (SIL Open Font License). The design pass followed [unslop](https://github.com/heydamir/unslop) by Damir Sokolovsky, CC BY 4.0.

## Change the code

You don't need this to run or test the app.

1. Install **Xcode 16.2**, Apple's app-building program. It needs macOS 14.5 or later. On Sonoma, get it from Apple's developer downloads page, because the App Store offers a version that is too new.
2. Double-click `PhotoBooth.xcodeproj`.
3. Press **Command + R** to run the app, or **Command + U** to run the tests.

Each time code is pushed here, GitHub builds the app, runs the tests, then opens the app and checks that whole groups save and print by themselves. A green check mark means all of that worked. On the main branch, it then publishes the new version, so booths offer it as an update.

## How the code is organized

| Folder | What it does |
|---|---|
| `PhotoBooth/App` | Starts the app and connects the pieces |
| `PhotoBooth/Camera` | The list of things any camera must do, the Canon camera and the simulated camera |
| `PhotoBooth/Booth` | Runs captures, and runs each group from start to finish (`GroupSequence.swift`) |
| `PhotoBooth/Displays` | Decides which screen belongs to the guests |
| `PhotoBooth/Screens` | The operator and guest windows |
| `PhotoBooth/Printing` | Reads borders, makes the finished page and sends it to the printer |
| `PhotoBooth/Borders` | The border library, cutting photo spots, and making borders with ChatGPT |
| `PhotoBooth/Backlog` | Turns a session's folder back into groups to look at and reprint |
| `PhotoBooth/Updates` | Checks GitHub for a newer version and installs it safely |
| `PhotoBooth/Storage` | Makes the session folders, and names and saves photos without replacing any |
| `PhotoBoothTests` | Automatic checks of the rules above |

The rest of the app only knows that it has "a camera", so the screens and photo saving work the same with the Canon and the simulated one.

## Canon's SDK

The EDSDK is Canon's licensed code for controlling its cameras. **Never add it to this repository.** The app loads it from your Mac when it starts, so GitHub never needs it. `.gitignore` is set up to skip files that start with `EDSDK`.

The plan for the next milestones is in `PHASE-1-PROMPT.md`.
