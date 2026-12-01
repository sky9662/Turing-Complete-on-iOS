"""Conservative read-only wrapper argument evidence; never emits disassembly."""
import argparse
from collections import Counter
import hashlib
import json
import pathlib
import re
import subprocess

WRAPPERS = ("_c_get_memory", "_c_get_persistent_memory", "_c_set_protection",
            "_c_jit", "_c_free_memory")
ARITY = {"_mmap": 6, "_munmap": 2, "_pthread_jit_write_protect_np": 1,
         "_sys_icache_invalidate": 2}
LABEL = re.compile(r"^\s*(_[A-Za-z0-9_.$]+):\s*$")
INSN = re.compile(r"^\s*[0-9a-fA-F]+:\s+(?:(?:[0-9a-fA-F]{2}|[0-9a-fA-F]{8})\s+)*([a-z][a-z0-9.]*)\b\s*(.*)")
UNKNOWN = ("unknown",)


def describe(value):
    if value[0] == "unknown": return {"unknown": True}
    if value[0] == "constant": return {"constant": value[1]}
    if value[0] == "argument": return {"entry_argument": value[1], "bits": value[2]}
    # Do not publish stack offsets or unrelated register values.
    return {"unknown": True}


def argument_evidence(instructions):
    """Only straight-line prefixes; stop before any unmodeled instruction.

    External calls follow AAPCS64 caller-clobber rules. This does not recover
    C types, explore branches, verify a generated kernel ABI or authorize use.
    """
    regs = {f"x{i}": ("argument", i, 64) if i < 8 else UNKNOWN for i in range(31)}
    regs["sp"] = ("stack", 0)
    memory = {}
    calls, transfers = [], []
    stop = "end_of_records"

    def key(name): return "x" + name[1:] if name.startswith("w") else name

    def get(name):
        if name in ("xzr", "wzr"): return ("constant", 0)
        if name.startswith("#"):
            try: return ("constant", int(name[1:], 0))
            except ValueError: return UNKNOWN
        value = regs.get(key(name), UNKNOWN)
        if name.startswith("w"):
            if value[0] == "constant": return ("constant", value[1] & 0xffffffff)
            if value[0] == "argument": return ("argument", value[1], 32)
            return UNKNOWN
        return value

    def put(name, value):
        if not re.fullmatch(r"[xw](?:[12]?\d|30)|sp", name): return False
        if name.startswith("w"):
            if value[0] == "constant": value = ("constant", value[1] & 0xffffffff)
            elif value[0] == "argument": value = ("argument", value[1], 32)
            else: value = UNKNOWN
        regs[key(name)] = value
        return True

    def location(operand):
        match = re.fullmatch(r"\[(sp|x29)(?:,\s*(#[+-]?(?:0x[0-9a-f]+|\d+)))?\](!)?", operand)
        if not match: return None
        base, offset, pre = match.groups()
        value = get(base)
        if value[0] != "stack": return None
        pos = value[1] + (get(offset)[1] if offset else 0)
        if pre: put(base, ("stack", pos))
        return pos

    for op, operands in instructions:
        args = re.split(r",\s*(?![^\[]*\])", operands.split(";", 1)[0].strip())
        if op in ("mov", "movz") and len(args) == 2:
            if not put(args[0], get(args[1])): stop = "unsupported_operand"; break
        elif op in ("add", "sub") and len(args) == 3:
            a, b = get(args[1]), get(args[2])
            if a[0] in ("constant", "stack") and b[0] == "constant":
                value = (a[0], a[1] + b[1] * (1 if op == "add" else -1))
                if value[0] == "constant": value = ("constant", value[1] & ((1 << 64) - 1))
            else: value = UNKNOWN
            if not put(args[0], value): stop = "unsupported_operand"; break
        elif op in ("stp", "ldp", "str", "ldr", "stur", "ldur"):
            pair = op in ("stp", "ldp")
            index = 2 if pair else 1
            if len(args) not in (index + 1, index + 2): stop = "unsupported_operand"; break
            pos = location(args[index])
            widths = [8 if r.startswith("x") else 4 for r in args[:index]]
            if pos is None or any(not re.fullmatch(r"[xw](?:[12]?\d|30)", r) for r in args[:index]):
                stop = "unmodeled_memory"; break
            for reg, width in zip(args[:index], widths):
                if op in ("stp", "str", "stur"):
                    # Invalidate overlapping prior saves, including mixed widths.
                    for old, (n, _) in list(memory.items()):
                        if old < pos + width and pos < old + n: del memory[old]
                    memory[pos] = (width, get(reg))
                else:
                    saved = memory.get(pos)
                    put(reg, saved[1] if saved and saved[0] == width else UNKNOWN)
                pos += width
            if len(args) == index + 2:
                base = args[index].strip("[]")
                before, delta = get(base), get(args[-1])
                if before[0] != "stack" or delta[0] != "constant": stop = "unsupported_operand"; break
                put(base, ("stack", before[1] + delta[1]))
        elif op in ("bl", "b"):
            target = re.search(r"(_[A-Za-z0-9_.$]+)", operands)
            if not target: stop = "unmodeled_branch"; break
            name = target.group(1)
            if name in ARITY:
                calls.append({"api": name, "arguments": [describe(get(f"x{i}")) for i in range(ARITY[name])],
                              "tail_call": op == "b"})
            if op == "b": stop = "tail_call"; break
            for i in range(19): regs[f"x{i}"] = UNKNOWN
            regs["x30"] = UNKNOWN
            memory.clear()
        elif op in ("br", "blr") and len(args) == 1:
            transfers.append({"target": describe(get(args[0])),
                              "integer_arguments": [describe(get(f"x{i}")) for i in range(8)],
                              "tail_transfer": op == "br"})
            stop = "indirect_transfer"; break
        elif op == "ret": stop = "return"; break
        elif op == "nop": continue
        else: stop = "unmodeled_instruction"; break
    return {"api_calls": calls, "indirect_transfers": transfers, "prefix_stop": stop,
            "complete_signature_recovered": False}


def summarize(text):
    wrappers = {name: [] for name in WRAPPERS}
    definitions, calls = set(), []
    current = None
    for line in text.splitlines():
        if line.strip().endswith("section"): current = None; continue
        label = LABEL.match(line)
        if label:
            current = label.group(1)
            definitions.add(current)
            continue
        instruction = INSN.match(line)
        if not instruction: continue
        op, operands = instruction.groups()
        if current in wrappers: wrappers[current].append((op, operands))
        if current and op in ("bl", "b"):
            target = re.search(r"(_[A-Za-z0-9_.$]+)", operands)
            if target and target.group(1) in WRAPPERS:
                calls.append((target.group(1), "stub" if "symbol stub for:" in operands else "in_image_named"))
    counts = Counter(calls)
    return {"wrapper_evidence": {name: argument_evidence(body) for name, body in wrappers.items() if name in definitions},
            "named_wrapper_calls": [{"wrapper": name, "kind": kind if kind == "stub" or name in definitions else "named_unresolved", "count": count}
                                    for (name, kind), count in sorted(counts.items())],
            "limits": "Straight-line argument provenance only. Stops at unmodeled instructions/branches/memory. Assumes AAPCS64 call clobbers. No C signatures, branch-path proof, kernel coverage, runtime authorization or game modification."}


def audit(directory, tool):
    result = {}
    for name in ("Turing Complete", "compile.dylib"):
        path = directory / name
        before = hashlib.sha256(path.read_bytes()).hexdigest()
        text = subprocess.check_output([tool, "--macho", "--arch=arm64", "--disassemble",
                                        "--symbolize-operands", str(path)], text=True,
                                       stderr=subprocess.PIPE, timeout=90)
        report = summarize(text)
        if set(report["wrapper_evidence"]) != set(WRAPPERS):
            raise ValueError("expected wrapper labels missing")
        if hashlib.sha256(path.read_bytes()).hexdigest() != before:
            raise ValueError("input changed during read-only audit")
        result[name] = report
    return {"binaries": result, "runtime_verified": False, "game_modified": False}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary_directory", type=pathlib.Path)
    parser.add_argument("--objdump", required=True)
    parser.add_argument("--output", required=True, type=pathlib.Path)
    args = parser.parse_args()
    output = args.output.resolve()
    input_root = args.binary_directory.resolve()
    bundle = next((p for p in (input_root, *input_root.parents) if p.suffix == ".app"), input_root)
    if output.is_relative_to(pathlib.Path(__file__).resolve().parents[1]) or output.is_relative_to(bundle):
        parser.error("private output must be outside the repository and input directory")
    data = audit(args.binary_directory, args.objdump)
    with output.open("x", encoding="utf-8") as handle:
        json.dump(data, handle, indent=2)
    print("Read-only ABI evidence saved outside the repository; runtime remains unverified")
