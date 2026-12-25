#!/usr/bin/env python3
"""Lets Musicx listen when its microphone button is tapped.

iOS closes an app that listens without saying why in its Info.plist. This adds
the two reasons to a decrypted YouTube Music .ipa; a reason the app already has
is left as it is. Run it before the tweak is put in.

    python3 allow-talking.py YouTubeMusic.ipa
"""
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

REASONS = {
    "NSMicrophoneUsageDescription": "Musicx listens while you say what playlist you want.",
    "NSSpeechRecognitionUsageDescription": "Musicx turns what you say into text to make your playlist.",
}


def main(ipa):
    ipa = os.path.abspath(ipa)
    with zipfile.ZipFile(ipa) as z:
        # The app's own, not those of its widgets and extensions.
        names = [n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)]
        if len(names) != 1:
            sys.exit(f"No app found in {os.path.basename(ipa)}.")
        data = z.read(names[0])
    info = plistlib.loads(data)
    missing = [k for k in REASONS if not str(info.get(k) or "").strip()]
    if not missing:
        print("The app may already listen; nothing to add.")
        return
    for key in missing:
        info[key] = REASONS[key]
    kind = plistlib.FMT_BINARY if data.startswith(b"bplist") else plistlib.FMT_XML
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, names[0])
        os.makedirs(os.path.dirname(path))
        with open(path, "wb") as f:
            plistlib.dump(info, f, fmt=kind, sort_keys=False)
        # Puts back just this one file; the rest of the .ipa isn't touched.
        subprocess.run(["zip", "-q", ipa, names[0]], cwd=folder, check=True)
    print("Added: " + ", ".join(missing))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: allow-talking.py <file.ipa>")
    main(sys.argv[1])
