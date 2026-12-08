# ThrowBack Client

A Hotline client for Mac OS X 10.5 Leopard on PowerPC Macs, written from scratch in
Objective-C and Cocoa.

*Dedicated to the memory of Epo, whose Nostalgia made Hotline feel at home on Mac OS X.*

ThrowBack follows the idea of Nostalgia, Epo's Mac OS X Hotline client: chat with the user
list beside it, news, files and trackers, in a clean Mac-like window. It goes its own way
in one respect: everything lives in one window, with a tab for each server you're
connected to. ThrowBack is an independent, original program. It contains no code or
artwork from Nostalgia.

![ThrowBack Client on a Power Mac G5](docs/screenshot.png)

## Download

Get `ThrowBack-<version>.dmg` from the [Releases](https://github.com/tagban/ThrowBack/releases)
page. Open it and drag **ThrowBack Client** into Applications.

**Requirements:** Mac OS X 10.5 (Leopard) on a PowerPC Mac. It is built and tested on a
Power Mac G5. G4 Macs running Leopard should work too, but haven't been tried.

## Features

- **One window, a tab per server.** A new tab opens on the connect page: an address form,
  your bookmarks, and the server lists of your trackers.
- **Inside each server tab:**
  - Chat: the user list beside public chat.
  - News: threaded news and the message board.
  - Files: browse, download and upload, with resource forks and type/creator kept.
  - A tab for each private conversation and each user info page.
- **User icons** from the [hlwiki.com](http://hlwiki.com/) icon archive. That includes
  full-width banner icons, which are drawn with the name over them. Preferences has a
  searchable picker over the whole archive.
- **Bookmarks** (passwords in the keychain) and **trackers**. The tracker list starts with
  the public trackers listed on hlwiki.com, and Add Tracker suggests them again if you remove one.
- **Transfers** in a panel along the bottom of the window.
- **Text encoding:** Mac Roman throughout, with UTF-8 text from newer clients shown
  correctly.

## Network use

ThrowBack connects only to the Hotline servers and trackers you choose, and to hlwiki.com
for user icons. It fetches the icon index (`ik0ns.csv`, checked at most once a day) and each
icon the first time it's needed, then keeps them in
`~/Library/Caches/io.github.tagban.throwback-client/`.

## Building from source

You need a PowerPC Mac with Mac OS X 10.5 and Xcode 3.1. On that Mac, from this folder:

```
xcodebuild -project ThrowBack.xcodeproj -configuration Release build
open "build/Release/ThrowBack Client.app"
```

To make the shareable disk image, run `tools/make-dmg.sh`; it writes `build/ThrowBack-<version>.dmg`.
The protocol core also builds and tests with `make && make test`, on Leopard or a modern Mac.

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for how the code is laid out, protocol notes,
and the local test setup (a [mobius](https://github.com/jhalter/mobius) server and a tiny
test tracker).

## License

MIT. See [LICENSE](LICENSE).
