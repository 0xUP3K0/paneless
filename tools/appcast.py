#!/usr/bin/env python3
"""Paneless – adds a release to appcast.xml (the update feed Sparkle reads).

Usage: appcast.py <version> <build> <min-macos> <dmg-url> <length> <ed-signature>
Release notes come from the version's section in CHANGELOG.md.
"""
import html
import re
import sys
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path

version, build, min_os, url, length, signature = sys.argv[1:7]

# Release notes: the "## <version>" section of the changelog, as simple HTML.
notes = []
section = re.search(rf"^## {re.escape(version)}\b.*?$(.*?)(?=^## |\Z)",
                    Path("CHANGELOG.md").read_text(), re.S | re.M)
for line in (section.group(1) if section else "").splitlines():
    line = line.strip()
    if not line.startswith("- "):
        continue
    text = html.escape(line[2:])
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    text = re.sub(r"`(.+?)`", r"<code>\1</code>", text)
    notes.append(f"<li>{text}</li>")
description = "<ul>" + "".join(notes) + "</ul>" if notes else "<p>Bug fixes and improvements.</p>"

item = f"""    <item>
      <title>Version {version}</title>
      <pubDate>{format_datetime(datetime.now(timezone.utc))}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{min_os}</sparkle:minimumSystemVersion>
      <description><![CDATA[{description}]]></description>
      <enclosure url="{url}" length="{length}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
    </item>
"""

path = Path("appcast.xml")
feed = path.read_text()
# Replace an existing entry for the same version, then put the new one first.
feed = re.sub(rf"    <item>\s*<title>Version {re.escape(version)}</title>.*?</item>\n", "", feed, flags=re.S)
marker = "    <language>en</language>\n"
if marker not in feed:
    sys.exit("appcast.xml: <language> line not found")
feed = feed.replace(marker, marker + item, 1)
path.write_text(feed)
print(f"appcast.xml: added version {version} (build {build})")
