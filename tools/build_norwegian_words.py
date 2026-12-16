"""Norwegian (bokmål) words with how common they are, for Norwegian in `latinLanguages`:
Data/norwegian_words.txt, which EnglishModel's Norwegian model reads next to english_words.txt.

From the OpenSubtitles frequency list of hermitdave/FrequencyWords (no_full.txt, CC BY-SA 4.0):
a word's rank becomes a SCOWL-like level, 10 (the most common) to 50. Letters a–z, æ, ø, å only,
lowercased. The list's tail is subtitle noise (names, typos, other languages), so only the first
60,000 words seen at least MIN_COUNT times are kept, three-letter words only among the first
15,000 (rt, nn, ufo-like fragments are frequent there), and one- and two-letter words only from
SHORT, picked by hand: the engine treats a short word as known Latin everywhere.

usage: python3 build_norwegian_words.py <no_full.txt> <out.txt>
Output: word<TAB>level, sorted by level then word.
"""
import re
import sys

no_path, out_path = sys.argv[1:3]
WORD = re.compile(r"^[a-zæøå]+$")
# Function words and everyday words of one or two letters (bokmål), none of them English.
SHORT = set("""
å i og er du de en et ei på om så nå ja da ut vi av ha la se si gå få bo by øl øy ås må to ny ta le ro dø sa
""".split())
# Dialect spellings frequent in subtitles that collide with everyday Korean keys (ska = 남).
EXCLUDE = {"ska"}
RANKS = [(1500, 10), (4000, 20), (10000, 35), (25000, 40), (60000, 50)]
MIN_COUNT = 10
THREE_LETTER_RANK = 15000

level: dict[str, int] = {}
rank = 0
for line in open(no_path, encoding="utf-8"):
    parts = line.split()
    if len(parts) != 2:
        continue
    w, count = parts[0].lower(), int(parts[1])
    if not WORD.match(w):
        continue
    rank += 1
    if count < MIN_COUNT or rank > RANKS[-1][0]:
        break
    if (len(w) <= 2 and w not in SHORT) or w in EXCLUDE:
        continue
    if len(w) == 3 and rank > THREE_LETTER_RANK:
        continue
    for limit, lv in RANKS:
        if rank <= limit:
            level[w] = min(level.get(w, 99), lv)
            break
with open(out_path, "w", encoding="utf-8") as out:
    for w, lv in sorted(level.items(), key=lambda kv: (kv[1], kv[0])):
        out.write(f"{w}\t{lv}\n")
print(f"{len(level)} Norwegian words")
