"""Builds Dex/Resources/SpeciesNames.json: Pokémon names in Japanese, Korean and Chinese -> English, so a search for
"Riolu" finds "リオル". Source: PokeAPI's pokemon_species_names.csv. Run: python3 design/species.py <csv>"""
import csv, json, sys
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "Dex/Resources/SpeciesNames.json"
# PokeAPI language ids: 1 ja-Hrkt, 3 ko, 4 zh-Hant, 9 en, 11 ja (kanji), 12 zh-Hans.
LOCAL = {1, 3, 4, 11, 12}

rows = list(csv.DictReader(open(sys.argv[1], encoding="utf-8")))
english = {r["pokemon_species_id"]: r["name"] for r in rows if r["local_language_id"] == "9"}
out = {}
for r in rows:
    if int(r["local_language_id"]) in LOCAL and r["pokemon_species_id"] in english and len(r["name"]) >= 2:
        out.setdefault(r["name"], english[r["pokemon_species_id"]])
OUT.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":"), sort_keys=True))
print(f"{len(out)} names -> {OUT}")
