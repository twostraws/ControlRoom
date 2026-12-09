<p align="center">
    <img src="https://www.hackingwithswift.com/files/controlroom/logo.png" alt="Control Room logo" width="400” maxHeight="91" />
</p>

<p align="center">
    <img src="https://img.shields.io/badge/macOS-13+-blue.svg" />
    <img src="https://img.shields.io/badge/Swift-5.8-brightgreen.svg" />
    <a href="https://twitter.com/twostraws">
        <img src="https://img.shields.io/badge/Contact-@twostraws-lightgrey.svg?style=flat" alt="Twitter: @twostraws" />
    </a>
</p>

Control Room is a macOS app that lets you control the simulators for iOS, tvOS, and watchOS – their UI appearance, status bar configuration, and more. It wraps Apple’s own **simctl** command-line tool, so you’ll need Xcode installed.

It can also control real devices paired with your Mac, by wrapping Apple’s **devicectl** tool, and its Monitor tab shows the screens of several devices and simulators side by side.

You’ll need Xcode 14.0 or later to build and use Control Room on your Mac. The device features need Xcode 15 or later, which is where devicectl first shipped; they have been tested with Xcode 27.2 and an iPad on iPadOS 27.2, so an older devicectl may be missing some of the commands used here.


## Installation

To try Control Room yourself, download the code and build it through Xcode. It’s built using SwiftUI, so you’ll need macOS Big Sur in order to run it. You will also need Xcode installed, because it relies on the **simctl** command being present – if you see an error that you’re missing the command line tools, go to Xcode's Preferences, choose the Locations tab, then make sure Xcode is selected for Command Line Tools.

Two things are optional:

- **Device Hub**, which comes with Xcode 27, for the “Open in Device Hub” buttons.
- **afcclient**, for deleting files on a device. It comes with [libimobiledevice](https://libimobiledevice.org) (`brew install libimobiledevice`). Without it the Delete button is hidden.


## Features

Control Room is packed with features to help you develop apps more effectively, including:

- Taking screenshots and movies, optionally adding the device bezels to your screenshots.
- Adjusting the system time and date to whatever you want, including Apple’s preferred 9:41.
- Controlling status of WiFi, cellular service, and battery.
- Opening the data folder for your app, or editing your `UserDefaults` entries.
- Overriding dark or light mode, language, accessibility options, and Dynamic Type content size.
- Activating slow animations in the simulator. This sadly does not work on a real device.
- Picking a custom user location from anywhere in the world.
- Starting, stopping, installing, and removing apps.
- Sending test push notifications or triggering deep links.
- Selecting colors from the simulator, converting them to UIKit or SwiftUI code, or even dragging directly into your asset catalog.

Plus there’s an optional menu bar icon adding quick actions such as re-sending the last push notification or re-opening your last deep link.

A few things to know about the simulator view:

- Boot, Shutdown, Take Screenshot and Start Recording are at the top of the System tab. Screenshot and recording each have a file type menu next to the button.
- Double-click a simulator’s name, device ID or paths to copy them, or right-click and choose Copy. This works whether or not the simulator is booted, and so do Open in Finder and Open in Terminal.
- Xcode 27 has no Simulator app, so Boot opens the simulator in Device Hub there, and a booted simulator has an Open in Device Hub button on the System tab and in its right-click menu.


## Real devices

Choose **Devices** at the top of the sidebar to list the devices that devicectl knows about. Selecting one gives you these tabs:

- **System**: laid out like the simulator’s System tab. Take a screenshot or record the screen, with the same file type menus as simulator captures. See the device’s name, model, OS version and device ID, and whether it is booted, paired, and connected by cable or over the network; double-click any of them to copy it. Open the device in Device Hub, reboot it, open a URL or a saved deep link, switch between light and dark, change the orientation, copy the clipboard in either direction, install an `.ipa` or `.app`, and pair or unpair it.
- **App**: choose an installed app, then launch, terminate, restart or uninstall it, or open a URL in Safari or in that app. The Files section of this tab is a Finder-style browser for the app’s data container, an app group container, or the device’s crash logs. App groups are offered in a menu when devicectl can report them; otherwise you type the identifier. Upload with the button or by dragging files in, download to your Mac, and delete if afcclient is installed. Crash logs are read-only.
- **Location**: simulate a location you pick on the map until you stop it.
- **Processes**: see what is running, filter the list, and quit or force quit a process.

Screenshots and recordings go to the same folder as simulator captures, which is your Desktop unless you have changed it, in the file types chosen in the menus next to the buttons.

Some things worth knowing:

- **Screen recording** uses the same capture path as QuickTime. macOS asks for camera access the first time, and the device shows its 9:41 demo status bar while it is being recorded. The screen is recorded as an H.264 `.mov` movie without audio, then converted if you chose a GIF or a compressed file. The device is found by its name, so two connected devices with the same name can’t be told apart.
- **Location** can only set latitude and longitude, because that is all devicectl offers. Control Room sends the position again every second, moved by about 10 cm, so that apps keep seeing a current GPS fix. Accuracy, altitude, speed and heading can’t be set.
- **Deleting files** goes through afcclient because devicectl has no way to delete a single item. The closest thing it has erases the app’s whole data container.
- **Status bar overrides, Face ID and the other simulator-only settings** are not available for devices, because devicectl does not offer them.
- All of this has only been used with an iPad, connected by cable. It has not been tried on an iPhone, Apple TV, Apple Watch or Vision Pro, and devicectl may offer fewer or different capabilities there. Devices reached over the network are untested too.


## Monitor

Choose **Monitor** at the top of the sidebar to see a thumbnail for every device and simulator you are monitoring.

- Start monitoring from the Monitor sidebar, from the right-click menu in the Simulators or Devices list, or from the System tab.
- Each screen is captured again every 1 to 30 seconds (2 by default). The latest frame of each screen is kept as one file in a folder you choose, which is `Pictures/Control Room Monitor` to begin with.
- The dot on each tile is green while the picture is current, yellow when it is getting old, and red over a black screen once the device has stopped answering.
- Double-click a tile to open that device in Device Hub.
- Each tile has a record button, which saves a movie of that screen alongside your other captures.


## Contribution guide

Any help you can offer with this project is most welcome – there are opportunities big and small so that someone with only a small amount of Swift experience can help.

Some suggestions you might want to explore:

- Handle errors in a meaningful way.
- Add documentation in the code or here in the README.
- Did I mention handling errors in a meaningful way?

You’re also welcome to try adding some tests, although given our underlying use of simctl that might be tricky. The device code is tested without a device attached, so `ControlRoomTests` is a good place to start.

If you spot any errors please open an issue and let us know which macOS and Xcode versions you’re using.

**Please ensure that SwiftLint returns no errors or warnings before you send in changes.**


## Credits

Control Room was originally designed and built by Paul Hudson, and is copyright © Paul Hudson 2023. The icon was designed by Raphael Lopes.

Control Room is licensed under the MIT license; for the full license please see the [LICENSE file](LICENSE). Many other folks have contributed features, fixes, and more to make Control Room what it is today. Control Room is built on top of Apple’s **simctl** command – the team who built that deserve the real credit here. The device features lean in the same way on Apple’s **devicectl**, and on **afcclient** from libimobiledevice for deleting files.

Swift, the Swift logo, and Xcode are trademarks of Apple Inc., registered in the U.S. and other countries.

If you find Control Room useful, you might find my website full of Swift tutorials equally useful: [Hacking with Swift](https://www.hackingwithswift.com).
