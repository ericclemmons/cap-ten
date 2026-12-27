# Cap Ten

An unofficial app for the REVIAN RED light-therapy cap. **It exists to work around one bug:** when two people share a cap,
Revian's app can credit the first person's session to the second person's phone and lock them out for the day.

Cap Ten does one thing: connect, run 10 minutes, and free the cap for the next person. No account and no internet connection.

![Ready, running, done, and dark mode](docs/screens.png)

<img src="docs/demo.gif" width="240" alt="A sped-up session in demo mode"> <img src="docs/widget.png" width="560" alt="Widgets: done today, start, low battery, running">

These images show demo mode, with a simulated cap. [Watch the video](docs/demo.mp4).

## Please read first

- **Not made, approved or supported by Revian or PhotonMD.** Their names are used only to say what this works with.
- **Personal project, no warranty, use it at your own risk.** The cap is an FDA-cleared medical device. This app isn't cleared by anyone.
- **Tested on one cap, firmware 71.** Another version may behave differently.
- **One 10-minute session per person per day.** That is the cap's cleared use. Cap Ten asks before a second one.
- Sessions run here don't appear in Revian's app. Cap Ten doesn't change the cap's software, so you can go back to their app at any time.
- If Revian fixes the bug, use their app.

## The bug

As best I can tell from how the app and cap behave:

1. A finished session stays on the cap until a phone collects it. The cap doesn't know whose session it was.
2. If the first phone doesn't collect it, the next phone to connect does.
3. Revian's app counts it for that phone's user, then locks the screen because "today's" treatment is done.

Cap Ten only counts a session on the phone that started it. An old record is cleared from the cap and changes nobody's history.

## What it does

- Start, pause and resume, with a countdown that comes from the cap itself.
- An iPhone widget to start a session and see the last seven days and the cap's battery. Also works with Siri and the Action button.
- The day turns over at 4 AM, so a session at 12:30 AM counts for the night before.
- History stays on the device. Each phone keeps its own.

## Install on a Mac

```sh
brew tap ericclemmons/tap
brew trust --cask ericclemmons/tap/cap-ten   # newer Homebrew asks for this on personal taps
brew install --cask ericclemmons/tap/cap-ten
```

Or download `Cap-Ten-Mac.zip` from [Releases](https://github.com/ericclemmons/cap-ten/releases/latest). It's signed and notarized, and needs macOS 14 or later.

## Install on an iPhone

It isn't on the App Store, so you install it yourself. You need a Mac, a cable and iOS 17 or later.

1. Install [Xcode](https://apps.apple.com/app/xcode/id497799835), open it, and add your Apple account under **Settings > Accounts**.
   Select your team, then **Manage Certificates > + > Apple Development**.
2. Get the code:
   ```sh
   brew install xcodegen
   git clone https://github.com/ericclemmons/cap-ten && cd cap-ten
   ```
3. Plug in the iPhone, unlock it and tap **Trust**.
4. Run `tools/install-iphone.sh`.
5. If it stops on Developer Mode, turn that on under **Settings > Privacy & Security > Developer Mode** on the phone, let it restart, and run step 4 again.
6. If the phone says the developer isn't trusted, allow it under **Settings > General > VPN & Device Management**.

**How long it lasts:** about a year with a paid Apple Developer account, 7 days with a free one. After that, run step 4 again. Your history is kept.

**No Xcode?** `Cap-Ten-unsigned.ipa` in Releases is meant for sideloading tools such as AltStore or Sideloadly, which sign it with your own
Apple account. I haven't tested that route, and the widget may not work with it.

## Something went wrong?

Tap the gear and **Share cap log**, then [open an issue](https://github.com/ericclemmons/cap-ten/issues) with it and your cap's firmware version.
The log holds only the times and messages between the app and the cap, but issues are public, so look it over first.

## For developers

```sh
open "build/mac/Cap Ten.app" --args -demo YES -demoSpeed 60   # after tools/build-mac.sh: try it without a cap
cd Core && swift test
```

The app is a pure state machine tested against a simulated cap: recorded real conversations, two-phone scenes, and thousands of random days
whose failures are cut down to the shortest story. [NOTES.md](NOTES.md) has the design and the Bluetooth protocol.

**Never send the cap its firmware-update command.** An interrupted update could brick it. Cap Ten has no code that does.

## License

[MIT](LICENSE). REVIAN and PhotonMD are names of their respective owners and are not covered by it.
