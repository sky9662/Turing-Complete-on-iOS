"""Reassemble our fixed synthetic fixture and check every immutable A64 word."""
import argparse
import pathlib
import re
import struct
import subprocess
import tempfile


def verify_fixture(clang, source, header_name, marker):
    root = pathlib.Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory() as temp:
        obj = pathlib.Path(temp) / "workload.o"
        subprocess.run([clang, "-target", "aarch64-none-elf", "-c",
                        str(root / source), "-o", str(obj)],
                       check=True, timeout=30)
        raw = obj.read_bytes()
    if raw[:6] != b"\x7fELF\x02\x01":
        raise ValueError("expected little-endian ELF64 fixture")
    shoff = struct.unpack_from("<Q", raw, 40)[0]
    size, count, strings = struct.unpack_from("<HHH", raw, 58)
    sections = [struct.unpack_from("<IIQQQQIIQQ", raw, shoff + i * size)
                for i in range(count)]
    names = raw[sections[strings][4]:][:sections[strings][5]]
    text = [s for s in sections if names[s[0]:].split(b"\0", 1)[0] == b".text"]
    if len(text) != 1:
        raise ValueError("expected one .text section")
    section = text[0]
    actual = raw[section[4]:][:section[5]]
    header = (root / header_name).read_text(encoding="utf-8")
    body = header.split(marker + "[] = {", 1)[1].split("};", 1)[0]
    expected = b"".join(struct.pack("<I", int(word, 16))
                        for word in re.findall(r"0x[0-9a-fA-F]+", body))
    if not actual or actual != expected:
        raise ValueError(f"{source} and fixed instruction words differ")
    # All branches/ADR in these fixtures are local. A relocation would mean
    # raw section bytes do not yet represent the linked instruction stream.
    if any(s[1] in (4, 9) and s[7] == sections.index(section) and s[5] for s in sections):
        raise ValueError("fixed fixture text must not contain relocations")
    print(f"PASS: {source} matches all {len(actual) // 4} A64 words")


def verify(clang):
    verify_fixture(clang, "workload.s", "workload_fixture.h", "tc_workload_words")
    verify_fixture(clang, "dispatch_fixture.s", "dispatch_fixture.h", "tc_dispatch_words")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--clang", default="clang")
    verify(parser.parse_args().clang)
