# Whisker

A native macOS menu bar app for Logitech mice. It opens a ring of actions from the thumb panel of the MX Master 4, gives the other buttons new jobs and changes the settings stored in the mouse, without Logi Options+.

- Action ring with 4 to 8 items, submenus and adjustable size and spacing
- Built-in actions, keyboard shortcuts, apps, files, links, text and Apple Shortcuts
- Different buttons and rings for each app
- DPI, SmartShift, click strength, scroll direction, vibration and panel pressure
- A 3D model to pick buttons from, and a page to test them
- Extensions made of scripts in any language

It needs macOS 26 or later.

## Supported mice

The MX Master 4 has been tested over Bluetooth. Other Logitech mice with HID++ 2.0 should show the buttons and settings they report, over Bluetooth or a Logi Bolt receiver, but nobody has tried them yet. Pairing with a Bolt receiver, firmware updates and Logitech Flow are not supported.

## Build

```sh
brew install xcodegen
xcodegen
open Whisker.xcodeproj
```

Set your own team in `project.yml`. macOS ties permissions to the signature, so an unsigned build asks again after every change.

`Scripts/release.sh` builds, signs and notarizes a zip. `Scripts/remove-logi-options.sh` removes Logi Options+ and all its data.

## Add a mouse

Every Logitech mouse with HID++ 2.0 works, with or without a profile. `logitech-mice.json` lists more mice, but only the MX Master 4 has a 3D model. A profile adds its proper name and a 3D model. Put a JSON file in `Whisker/Mice`, or in `~/Library/Application Support/Whisker/Mice` to try it without building:

```json
{
  "name": "MX Master 4",
  "products": ["B042", "B048"],
  "model": "mx-master-4"
}
```

`products` are the USB product IDs, and the optional `model` is the name of a USDZ file next to it. In the model, name each clickable part `control_` and its control ID, such as `control_00C3`. The Test page shows the control IDs of your mouse. New button names go in `Control.swift`.

## Write an extension

Choose Create Example on the Extensions page, or make a folder in `~/Library/Application Support/Whisker/Extensions` with a `manifest.json`:

```json
{
  "name": "Example",
  "description": "Shows which app is in front.",
  "symbol": "sparkles",
  "actions": [
    { "id": "front-app", "title": "Name Front App", "symbol": "app.badge", "script": "front-app.sh", "arguments": [] }
  ]
}
```

`symbol` is the name of an SF Symbol. Executable scripts run directly, others in zsh. The bundle ID of the app in front is in `WHISKER_FRONT_APP`. Extensions stay off until you turn them on, because their scripts can do everything you can.

## License

The code is under the [MIT license](LICENSE). The 3D model is not: it is based on [Logitech MX Master 4 3D Scan](https://www.printables.com/model/1750909-logitech-mx-master-4-3d-scan) by Noah under [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/), so remove it before any commercial use. See [its credits](Whisker/Models/CREDITS.md).

[Solaar](https://github.com/pwr-Solaar/Solaar) and [MXMasterMac](https://github.com/stone5202/MXMasterMac) documented most of the protocol. Whisker is not made or endorsed by Logitech.
