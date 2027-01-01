"""Words the text around them decides, typed through a real session (araso-cli --type).

- continued: the rest of a Korean word typed right after its beginning (환 + dudgkqslek, #108),
  every top word cut between every two syllables; and what must stay English after Hangul: an
  English word (삼성 + github) and one with a Korean particle (삼성 + githubdptj).
- first: a Korean word that starts the line, with a Korean word after it (so rkqtdmfh → 내 값으로,
  #49; ARASO_FIX_PREVIOUS=1 for `fixPreviousWord`); and an English word that starts the line, with a
  Korean word after it, which must stay.
- numbers: numbers with Korean units, joined by - (30분-1시간) or by nothing (2박3일), #119; and
  names with digits and symbols (utf-8, k8s) and Latin units (5cm-10cm), which must stay as typed.

The words are the frequency lists', so the counts say how a change moves them, not how often a
person meets them: each word counts once.

usage: python3 eval_neighbors.py <araso-cli> <ko_50k.txt> <en_50k.txt> [--list [N]]
Prints wrong / typed for each row, with Japanese off and on; --list also prints N failures (20) per row.
"""
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

from eval_context import top_words
from eval_particles import CAPS, KOREAN, TECH, common_words
from make_eval import ENGLISH_WORD, HANGUL_WORD, keys_for

# What comes before or after hardly changes the counts, so a few of each.
BEFORE = "삼성 오늘 이".split()
AFTER = "값으로 했어요".split()
UNITS = "초 분 시 시간 일 주 개월 월 년 개 명 원 살 층 번 권 장 회 박 만원".split()
RANGES = [(1, 2), (2, 3), (3, 5), (10, 20), (30, 40)]
PAIRS = [("분", "시간"), ("시간", "일"), ("일", "주"), ("주", "개월"), ("개월", "년")]
JOINED = [("박", "일"), ("시", "분"), ("월", "일"), ("분", "초"), ("년", "개월"), ("시간", "분")]
NAMES = """utf-8 k8s cmd0 en_s2c src_dir mp3 h264 x86_64 base64 sha256 gpt-4 iso-8859-1 a11y i18n s3
2fa 3d 4k 1080p 5g 10px 100ms 30fps 12pt 16gb 1st 2nd 3rd 10th v1-2 t1-t2 b2b 24h-48h 5kg-10kg""".split()
# Latin units, as 5cm and 5cm-10cm. Not wh and vh, whose keys count in Korean too (5조, 5포).
LATIN = """kg g mg cm mm km m ml l cc kb mb gb tb ms s sec hr hrs h d day days week px pt em rem fr ft in hz khz mhz
ghz db w kw kwh mah v a k fps rpm dpi bps mbps bit bits x st nd rd th am pm usd krw""".split()


def rows(ko_path, en_path):
    korean = top_words(ko_path, HANGUL_WORD, 10000)
    english = top_words(en_path, ENGLISH_WORD, 5000)
    fronts = common_words(en_path) + TECH + CAPS

    yield "continued: Korean word", [(f"{w[:i]}\t{keys_for(w[i:])}", w) for w in korean for i in range(1, len(w))]
    yield "continued: English stays", [(f"{b}\t{w}", b + w) for b in BEFORE for w in english]
    yield "continued: English + particle", [(f"{b}\t{w}{keys_for(p)}", b + w + p)
                                            for b in BEFORE[:2] for w in fronts for p in KOREAN]
    yield "first: Korean word", [(f"{keys_for(w)} {keys_for(a)} wnj", f"{w} {a} 줘") for w in korean[:5000] for a in AFTER]
    yield "first: English stays", [(f"{w} {keys_for(a)} wnj", f"{w} {a} 줘") for w in english for a in AFTER]

    numbers = [f"{a}{u}-{b}{u}" for a, b in RANGES for u in UNITS]
    numbers += [f"{a}{u}-{b}{v}" for a, b in RANGES for u, v in PAIRS]
    yield "numbers: joined by -", [("".join(keys_for(c) if c >= "가" else c for c in n), n) for n in numbers]
    numbers = [f"{a}{u}{b}{v}" for a, b in RANGES for u, v in JOINED]
    yield "numbers: joined by nothing", [("".join(keys_for(c) if c >= "가" else c for c in n), n) for n in numbers]
    yield "numbers: names stay", [(n, n) for n in NAMES]
    yield "numbers: Latin units stay", [(n, n) for u in LATIN for n in (f"5{u}", f"5{u}-10{u}")]


def typed(cli, lines, japanese):
    out = subprocess.run([cli, "--type", *(["--japanese"] if japanese else [])], input="".join(l + "\n" for l in lines),
                         capture_output=True, text=True, check=True).stdout.splitlines()
    assert len(out) == len(lines), f"{len(out)} answers for {len(lines)} lines"
    return [line.rsplit("\t", 1)[1] for line in out]


def main():
    cli, ko_path, en_path = sys.argv[1:4]
    listed = 0
    if "--list" in sys.argv:
        after = sys.argv[sys.argv.index("--list") + 1:]
        listed = int(after[0]) if after else 20

    # Pieces small enough that every core stays busy to the end; each line has its own session.
    size = 2000
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        jobs = [(name, japanese, [(cases[i:i + size], pool.submit(typed, cli, [k for k, _ in cases[i:i + size]], japanese))
                                  for i in range(0, len(cases), size)])
                for name, cases in rows(ko_path, en_path) for japanese in (False, True)]
        for name, japanese, pieces in jobs:
            wrong = [(k, want, got.rstrip(" ")) for cases, job in pieces
                     for (k, want), got in zip(cases, job.result()) if got.rstrip(" ") != want]
            total = sum(len(cases) for cases, _ in pieces)
            print(f"{name:32} ja {'on ' if japanese else 'off'} {len(wrong):6}/{total:<6} {100 * len(wrong) / total:6.2f}%", flush=True)
            for k, want, got in wrong[:listed]:
                print(f"    {k.replace(chr(9), ' + ')}  want {want}  got {got}")


if __name__ == "__main__":
    main()
