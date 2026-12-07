# Local test server

ThrowBack is tested against [mobius](https://github.com/jhalter/mobius), a Hotline server
written in Go, running on your own machine. That way tests never show up on public servers.

`config/` is a mobius configuration based on mobius's sample config (MIT). It adds:
- seeded threaded news (`ThreadedNews.yaml`);
- a message board with some UTF-8 text;
- a `Files/` tree with an Uploads folder.

Not included:
- **Accounts (`config/Users/`).** Copy mobius's sample accounts, or make your own:
  `hashpw/` prints the bcrypt hash mobius expects for a password.
- **`config/banner.jpg`.** Copy it from mobius's sample config, or remove `BannerFile` from
  `config.yaml`.
- **The 6 MB `Files/Software/Big Sample.bin`.** Make one with
  `head -c 6000000 /dev/urandom > "config/Files/Software/Big Sample.bin"`.

Build mobius with Go, then run it from this folder:

```
./mobius -config ./config -bind 5500 -log-level debug -log-file ./mobius.log
```

It listens on port 5500 (files on 5501). Tracker registration is off.

`tracker/test-tracker.py [bind-address] [port]` is a tiny tracker (port 5498) that lists a
fixed set of servers, for testing the tracker list.
