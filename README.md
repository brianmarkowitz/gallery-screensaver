# Gallery

Gallery turns your Mac into a rotating display of framed photographs. Choose Apple Photos albums, folders, individual images, or a mix. Each picture fits inside the frame without cropping.

- Choose charcoal, walnut, oak, brass, white, or no frame. **Cycle** switches finishes with each picture.
- Adjust the print size, mat width, mat color, and wall color.
- Set the time per photo from five seconds to an hour. Choose a random starting point, shuffle, or play forward or backward. Crossfade is optional.
- Search the thumbnail grid, toggle individual pictures, or select and deselect everything matching a filter. Excluding a picture leaves the original untouched.

## Build and install

Use macOS 13 or later and Apple's Command Line Tools or Xcode. Run the following commands in Terminal on the Mac that will display the photos. Use your normal account. The build targets the local Mac's Intel or Apple silicon architecture and signs both bundles locally.

The build and tests have run on Intel with macOS Ventura 13.7.8 and Apple silicon with macOS 27.3. Both use the same source.

~~~sh
git clone https://github.com/brianmarkowitz/gallery-screensaver.git
cd gallery-screensaver
./build.sh
./test.sh
./install.sh
~~~

The installer registers a per-user background refresh job and opens **Gallery Settings**. It leaves the active screen saver unchanged.

1. In **Photos**, use **Connect Photos** to choose albums, or use **Add** under **Folders** to choose a folder in Finder. Photos access is optional for Finder sources. Include subfolders if you like.
2. Click thumbnails to include or exclude photos. A checkmark means a photo is selected. A Photos item or file selected through multiple sources appears once.
3. In **Appearance**, try different finishes and use **Full screen** to preview. Use the arrow keys to browse, Space to pause or play, and Escape to return. Click **Save Changes**.
4. Select **Gallery** in System Settings. On Ventura, open **Screen Saver**. On newer versions that put screen savers under **Wallpaper**, open **Wallpaper → Screen Saver → Custom → Other**. Reopen System Settings if the new saver hasn't appeared yet.

To edit the slideshow later, open **Gallery Settings** from Spotlight or your Applications folder. The small System Settings preview changes every five seconds. Full-screen playback uses your chosen interval.

## Browse while the screen saver runs

Press **←** for the previous photo or **→** for the next. The arrows wrap around the current order, including a shuffled set. Each change restarts the display timer. Move the mouse or press another key to leave the saver.

Gallery temporarily registers the two arrow shortcuts during full-screen playback. The small System Settings preview leaves the keyboard alone. macOS handles dismissal and password prompts. If the Mac is locked or the host prevents shortcut registration, an arrow may wake the Mac instead. The editor’s **Full screen** preview also supports the arrows and keeps its Space shortcut for pause and play.

## Choose individual pictures

In **Gallery Settings → Photos**, click **Photos…** under **Individual photos**. Drag **Size** to the right for larger pictures. The grid ranges from seven photos across to one and remembers your setting.

Click a picture to select it, or click its magnifying glass for a large, uncropped preview. Use the arrows to browse and **Select photo** to pick one. Click **Grid** to return. Your picks stay selected as you switch albums. **Search Photos…** opens Apple’s picker and adds its results to your current picks.

Click **Add** to bring your picks into the editor, then **Save Changes** to apply them. **Cancel** discards the picks from this visit.

## Optional first-run setup

To initialize a fresh installation with a single album, run the installer with the editor closed and pass the album name at launch. macOS will ask for Photos access. Gallery only saves this initial selection if exactly one nonempty album matches and there is no existing selection.

~~~sh
./install.sh --no-open
open "$HOME/Applications/Gallery Settings.app" --args --album "Vacation"
~~~

## Local storage and refresh

The editor creates a private folder at ~/Pictures/Gallery Screen Saver containing display-sized JPEGs, source references, settings, and a playback list. The screen saver reads that list. The selection starts empty. Gallery does not upload pictures or contact an external service. Apple Photos may download images from iCloud for previews and playback.

A LaunchAgent refreshes saved sources at login and about every ten minutes while signed in. Changes take effect the next time the screen saver starts. If a source is unavailable, prior copies can remain visible until the next successful refresh. Reconnect external drives or remove unavailable sources in the editor. Keep sensitive pictures out of any slideshow that others can see.

## Updating and removal

To update, quit Gallery Settings, run `git pull --ff-only` in the checkout, then repeat the build, test, and install commands. Locally signed builds can require renewed Photos permission.

To remove Gallery, select a different screen saver and quit the editor. Stop the background job in Terminal.

~~~sh
launchctl bootout "gui/$(id -u)/io.github.brianmarkowitz.gallery.sync"
~~~

Move these items to the Trash using Finder's **Go → Go to Folder**.

- ~/Library/LaunchAgents/io.github.brianmarkowitz.gallery.sync.plist
- ~/Applications/Gallery Settings.app
- ~/Library/Screen Savers/Gallery.saver
- ~/Pictures/Gallery Screen Saver (display copies and configuration)

The tests use generated fixtures in a temporary folder. They do not require Photos access or a Gallery installation.
