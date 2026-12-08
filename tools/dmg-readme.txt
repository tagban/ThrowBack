ThrowBack Client
================

A Hotline client for Mac OS X 10.5 Leopard on PowerPC Macs.

Dedicated to the memory of Epo, whose Nostalgia made Hotline feel at home
on Mac OS X.


Installing
----------
Drag "ThrowBack Client" onto the Applications folder in this window, then open
it from Applications. Nothing else needs installing.

Requirements: Mac OS X 10.5 (Leopard) on a PowerPC Mac. It is built and tested
on a Power Mac G5; G4 Macs running Leopard should work too, but haven't been
tried.


Getting started
---------------
- The window opens on a "New Connection" tab. Type a server address
  (host or host:port; the port is 5500 unless you give another), a login and
  password if you have an account, and your nickname, then click Connect.
- Each server gets its own tab along the top. Click + (or File > New Tab) to
  connect to another one.
- Inside a server tab: Chat (the user list beside public chat), News, Files,
  and a tab for each private message or user info page.
- Bookmarks > Add Bookmark (Cmd-D) saves the server you're on. Passwords are
  kept in your keychain.
- Trackers: the connect page's sidebar lists them under TRACKERS, starting
  with the public trackers. Click one to see its servers. To add another,
  click Add Tracker... at the end of the list (or choose Bookmarks > Add
  Tracker...).
- Downloads go to your Downloads folder; Window > Show Transfers (Shift-Cmd-T)
  shows their progress.
- Preferences: your nickname and your icon. The icon picker searches the
  hlwiki.com icon archive.


What it connects to
-------------------
Only the Hotline servers and trackers you choose, and hlwiki.com for user
icons: the icon index (ik0ns.csv, checked at most once a day) and each icon
as it's needed. Icons are cached in
  ~/Library/Caches/io.github.tagban.throwback-client/


Removing it
-----------
Drag the app to the Trash. Its settings, bookmarks and trackers are in
  ~/Library/Preferences/io.github.tagban.throwback-client.plist
and saved passwords are keychain items named "ThrowBack Client" (Keychain
Access, in Applications/Utilities).


Source and license
------------------
https://github.com/tagban/ThrowBack
Copyright (c) 2026 tagban. MIT License (see LICENSE in the source).
ThrowBack is an independent, original program; it contains no code or artwork
from Nostalgia.
