"""Hangul syllable and syllable-bigram counts from Korean sentences, for the heuristic's Korean model.

usage: python3 build_korean_syllables.py <kor_sentences.tsv> <korean_syllables.txt>
Input: Tatoeba's per-language export (id<TAB>lang<TAB>text). Output: syllable<TAB>count (1 char),
followed by bigram<TAB>count (2 chars, with ^ and $ word boundaries, count >= 2).
"""
import re
import sys
from collections import Counter

counts = Counter()
bigrams = Counter()
for line in open(sys.argv[1], encoding="utf-8"):
    text = line.rstrip("\n").split("\t")[-1]
    counts.update(ch for ch in text if "가" <= ch <= "힣")
    for word in re.findall(r"[가-힣]+", text):
        seq = ["^", *word, "$"]
        for i in range(1, len(seq)):
            bigrams[seq[i - 1] + seq[i]] += 1
with open(sys.argv[2], "w", encoding="utf-8") as out:
    for syllable, n in counts.most_common():
        out.write(f"{syllable}\t{n}\n")
    for pair, n in bigrams.most_common():
        if n >= 2:
            out.write(f"{pair}\t{n}\n")
