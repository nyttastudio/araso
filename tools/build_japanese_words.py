"""Japanese kana words with their counts, for the heuristic's Japanese word floor.

Input is ja_tokens.jsonl from tools/ja_romaji.swift (Tatoeba sentences, CC-BY 2.0 FR).
Uses the exact same 90/10 held-out split as tools/build_kana_model.py, so evaluation phrases
in eval.tsv never contribute to the word list.

usage: python3 build_japanese_words.py <araso-cli> <ja_tokens.jsonl> <japanese_words.txt> [min_count=10]
Output: kana<TAB>count, clean kana words of 2+ kana, most frequent first.
"""
import hashlib
import json
import subprocess
import sys
from collections import Counter


def held_out(text: str) -> bool:
    return int(hashlib.sha1(text.encode()).hexdigest(), 16) % 10 == 0


def to_kana(cli: str, romaji: list[str]) -> list[tuple[str, int]]:
    res = subprocess.run([cli, "--kana"], input="\n".join(romaji) + "\n", capture_output=True, text=True, check=True)
    out = []
    for line in res.stdout.splitlines():
        kana, stray = line.rsplit("\t", 1)
        out.append((kana, int(stray)))
    return out


def main():
    cli, tokens_path, out_path = sys.argv[1:4]
    min_count = int(sys.argv[4]) if len(sys.argv) > 4 else 10
    romaji_counts = Counter()
    for line in open(tokens_path, encoding="utf-8"):
        d = json.loads(line)
        if held_out(d["text"]):
            continue
        for t in d["tokens"]:
            r = t["romaji"]
            if not t["latin"] and r.isascii() and r.isalpha():
                romaji_counts[r.lower()] += 1

    romaji_list = list(romaji_counts.keys())
    kana_counts = Counter()
    for r, (kana, stray) in zip(romaji_list, to_kana(cli, romaji_list)):
        if stray == 0 and len(kana) >= 2:
            kana_counts[kana] += romaji_counts[r]

    kept = 0
    with open(out_path, "w", encoding="utf-8") as out:
        for word, n in kana_counts.most_common():
            if n >= min_count:
                out.write(f"{word}\t{n}\n")
                kept += 1
    print(f"japanese words kept={kept} (min_count={min_count})")


if __name__ == "__main__":
    main()
