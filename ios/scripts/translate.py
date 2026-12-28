#!/usr/bin/env python3
"""Writes the English half of the string catalogs.

Build once, then run `python3 scripts/translate.py`. It collects the strings the compiler found, keeps
what is already translated in App/ and Widget/Localizable.xcstrings, adds `key|English` lines from an
optional file and lists what is still missing.
"""
import glob, json, os, sys

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(here)
new = dict(line.rstrip("\n").split("|", 1) for line in open(sys.argv[1]) if "|" in line) if len(sys.argv) > 1 else {}
missing = set()
for target, folder in {"VibeHealth": "App", "VibeHealthWidget": "Widget"}.items():
    keys = set()
    for path in glob.glob(f"build/dd/Build/Intermediates.noindex/VibeHealth.build/*/{target}.build/**/*.stringsdata", recursive=True):
        data = json.load(open(path))
        if os.path.exists(data["source"]):
            keys |= {entry["key"] for entry in data["tables"].get("Localizable", [])}
    file = f"{folder}/Localizable.xcstrings"
    old = json.load(open(file))["strings"] if os.path.exists(file) else {}
    strings = {}
    for key in sorted(keys):
        text = new.get(key) or old.get(key, {}).get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value")
        if text:
            strings[key] = {"localizations": {"en": {"stringUnit": {"state": "translated", "value": text}}}}
        elif any(letter.isalpha() for letter in key.replace("%lld", "").replace("%@", "")):
            missing.add(key)
            strings[key] = {}
    json.dump({"sourceLanguage": "de", "strings": strings, "version": "1.0"}, open(file, "w"), ensure_ascii=False, indent=2, sort_keys=True)
    print(file, len(strings))
print("missing:", *sorted(missing), sep="\n  ")
