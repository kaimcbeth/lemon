#!/usr/bin/env python3
"""Writes Lemon's update feeds for a build.

  mac:      python3 tool/update_feeds.py mac Lemon-mac.zip <build> appcast.xml
            Signs the zip with the Sparkle EdDSA key in $SPARKLE_PRIVATE_KEY
            (base64 of the 32-byte seed) and writes a Sparkle appcast.
  android:  python3 tool/update_feeds.py android Lemon-android.apk <build> android.json
  windows:  python3 tool/update_feeds.py windows Lemon-windows-setup.exe <build> windows.json

The version name and release notes come from the top entry of site/changelog.json.
Download links point at the "latest" GitHub release, which the build replaces each
time; the website redirects /appcast.xml and /update/*.json there.
"""
import base64
import email.utils
import html
import json
import os
import sys
from pathlib import Path

RELEASE = "https://github.com/kaimcbeth/lemon/releases/download/latest"
ROOT = Path(__file__).resolve().parent.parent


def latest_changes():
    entries = json.loads((ROOT / "site" / "changelog.json").read_text())
    return entries[0]


def version_name():
    return str(latest_changes()["version"])


def sign(path: Path, key_b64: str) -> str:
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

    raw = base64.b64decode(key_b64.strip())
    # Sparkle's generate_keys has exported both the 32-byte seed and seed+public (64).
    key = Ed25519PrivateKey.from_private_bytes(raw[:32])
    return base64.b64encode(key.sign(path.read_bytes())).decode()


def public_key() -> str:
    """The SUPublicEDKey that patch_platforms.sh builds into the app."""
    import re
    text = (ROOT / "tool" / "patch_platforms.sh").read_text()
    return re.search(r"SUPublicEDKey string ([A-Za-z0-9+/=]+)", text).group(1)


def check_signature(path: Path, signature: str):
    """Fails the build if the secret doesn't match the key inside the app, which
    would otherwise make every update be rejected on people's Macs."""
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
    from cryptography.exceptions import InvalidSignature

    pub = Ed25519PublicKey.from_public_bytes(base64.b64decode(public_key()))
    try:
        pub.verify(base64.b64decode(signature), path.read_bytes())
    except InvalidSignature:
        sys.exit("SPARKLE_PRIVATE_KEY does not match SUPublicEDKey in tool/patch_platforms.sh")


def mac(archive: Path, build: int, out: Path):
    key = os.environ.get("SPARKLE_PRIVATE_KEY", "")
    if not key:
        sys.exit("SPARKLE_PRIVATE_KEY is not set")
    c = latest_changes()
    notes = "".join(f"<li>{html.escape(x)}</li>" for x in c.get("changes", []))
    signature = sign(archive, key)
    check_signature(archive, signature)
    desc = f"<h2>{html.escape(c.get('title', ''))}</h2><ul>{notes}</ul>"
    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Lemon</title>
    <link>https://lemonmusic.app</link>
    <item>
      <title>Lemon {html.escape(version_name())}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version_name())}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
      <description><![CDATA[{desc}]]></description>
      <enclosure url="{RELEASE}/{archive.name}" length="{archive.stat().st_size}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
    </item>
  </channel>
</rss>
"""
    out.write_text(xml)


def android(package: Path, build: int, out: Path):
    """Also writes the Windows feed, which has the same shape."""
    c = latest_changes()
    out.write_text(json.dumps({
        "version": version_name(),
        "build": build,
        "url": f"{RELEASE}/{package.name}",
        "title": c.get("title", ""),
        "notes": c.get("changes", []),
    }, indent=2))


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "version":
        print(version_name())
    elif len(sys.argv) == 5 and sys.argv[1] in ("mac", "android", "windows"):
        fn = mac if sys.argv[1] == "mac" else android
        fn(Path(sys.argv[2]), int(sys.argv[3]), Path(sys.argv[4]))
    else:
        sys.exit(__doc__)
