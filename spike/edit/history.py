"""Spike #143: does load history alone move the §9.1 metrics? The original preset against the same file padded with an
XML comment (identical content, longer load), both rendered at the same start sample.

    python3 spike/edit/history.py PRESET ...   (card paths on firmware/pack)
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import common  # noqa: E402
from common import scripts  # noqa: E402
from tools.parity import metrics  # noqa: E402

START = 8820

card = common.make_card("card-history")
out = common.SCRATCH / "history"
for rel in sys.argv[1:]:
    text = (card / rel).read_text()
    padded = Path(rel).with_name(Path(rel).stem + " padded.XML")
    pad = "\n" * 4000  # whitespace: the firmware reader freezes (E365) on a long comment
    (card / padded).write_text(text.replace("<sound", pad + "<sound", 1))
    lines = scripts.build("synth", rel)
    feats = {}
    for tag, path in (("orig", rel), ("padded", str(padded))):
        wav = out / f"{Path(rel).stem}.{tag}.wav"
        common.run(card, scripts.build("synth", path), wav, tag, start_sample=START)
        feats[tag] = metrics.analyse(str(wav), lines, align_to=feats.get("orig"))
    worst = metrics.compare(feats["orig"], feats["padded"])["worst"]
    print(Path(rel).stem, {m: round(v, 2) for m, v in worst.items() if v is not None})
