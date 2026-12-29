#!/usr/bin/env python3
"""Cek struktur runbook terhadap RULES.md.

Dipakai test dan manual: python3 scripts/check-runbook-structure.py [file]
Exit 1 bila ada pelanggaran.
"""
import re
import sys
from pathlib import Path

ALLOWED_OUTSIDE = ("Referensi:", "Langkah:", "Nilai yang diisi:", "Ekspektasi:")
FENCE_LANGS = {"bash", "yaml", "json", "sql"}


def check(path):
    lines = Path(path).read_text().splitlines()
    errors = []
    inside = False
    lang = None
    block = []
    start = 0
    headings = []

    for no, line in enumerate(lines, 1):
        if line.startswith("```"):
            if not inside:
                inside = True
                lang = line[3:].strip()
                block = []
                start = no
            else:
                inside = False
                if lang not in FENCE_LANGS:
                    errors.append(f"{start}: pagar ``` tanpa bahasa atau bahasa tidak diizinkan: {lang!r}")
                if lang == "bash" and not any("# ekspektasi:" in x for x in block):
                    errors.append(f"{start}: blok bash tanpa gate # ekspektasi:")
                if lang == "bash" and block:
                    last = [x for x in block if x.strip()][-1]
                    if not last.strip().startswith("#"):
                        errors.append(f"{start}: gate bukan di akhir blok bash")
            continue
        if inside:
            block.append(line)
            continue

        stripped = line.strip()
        if not stripped:
            continue
        if stripped.startswith("#"):
            headings.append((no, stripped))
            continue
        if (stripped.startswith("|") or stripped.startswith("- ") or stripped.startswith("> ")
                or re.match(r"^\d+\. ", stripped) or stripped in ALLOWED_OUTSIDE or stripped == "---"):
            continue
        errors.append(f"{no}: prosa di luar blok bash: {stripped[:70]}")

    if inside:
        errors.append(f"{start}: blok tidak ditutup")

    for no, text in headings:
        m = re.match(r"^(#{1,4}) ((?:\d+\.)*\d+) ", text)
        if not m:
            continue
        level = len(m.group(1))
        depth = m.group(2).count(".") + 1
        if level >= 2 and depth != level:
            errors.append(f"{no}: header H{level} memakai nomor {m.group(2)} ({depth} level)")

    urls = {}
    for no, line in enumerate(lines, 1):
        m = re.match(r"^- (https?://\S+)\s*$", line.strip())
        if m:
            if m.group(1) in urls:
                errors.append(f"{no}: URL ganda {m.group(1)} (sudah di baris {urls[m.group(1)]})")
            else:
                urls[m.group(1)] = no

    sections = [(no, t) for no, t in headings if t.startswith("# Section ")]
    for i, (no, _) in enumerate(sections):
        end = sections[i + 1][0] if i + 1 < len(sections) else len(lines)
        body = "\n".join(lines[no:end])
        if "Referensi:" not in body or "https://" not in body:
            errors.append(f"{no}: section tanpa Referensi atau URL")

    for no, line in enumerate(lines, 1):
        if "—" in line or "–" in line:
            errors.append(f"{no}: em dash atau en dash")
        if "runbook-confluent-v" in line and re.search(r"runbook-confluent-v\d+\.\d+\.\d+\.md", line):
            errors.append(f"{no}: nama runbook ber-versi ditulis hardcode")

    return errors


def main():
    default = "docs/runbook-confluent-dev-v0.11.2.md"
    path = sys.argv[1] if len(sys.argv) > 1 else default
    errors = check(path)
    for e in errors:
        print(e)
    print(f"{path}: {len(errors)} pelanggaran")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
