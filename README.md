# dori-dock

A macOS app for talking to the Dori installed on your own Mac, by voice or text:
a small floating panel that stays on screen, and a main window for threads and history.

> dori-dock is an unofficial, independent macOS client for Dori. It is not affiliated with or endorsed by Sisyphus Labs. "Dori" is a trademark of its respective owner.

## Build

Requires macOS 14 or later and Xcode (Swift 6).

```sh
swift build
swift test
scripts/build-app.sh   # prints the path of build/dori-dock.app
```

## License

[MIT](LICENSE). dori-dock sends no telemetry.

Git conventions: [docs/contributing/git](docs/contributing/git/)
