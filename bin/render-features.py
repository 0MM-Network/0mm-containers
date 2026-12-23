#!/usr/bin/python3
import argparse
import os
import re
import sys

try:
    from gherkin.parser import Parser as OfficialParser
    from gherkin.errors import CompositeParserException
    HAS_OFFICIAL = True
except ImportError:
    OfficialParser = None
    CompositeParserException = Exception
    HAS_OFFICIAL = False


class RenderError(Exception):
    pass


STEP_RE = re.compile(r"^(Given|When|Then|And|But|\*)\s+(.*)$")
TAG_RE = re.compile(r"@\S+")
BACKTICK = chr(96)
BACKTICK3 = BACKTICK * 3


def parse_table_row(line):
    inner = line.strip()
    if not (inner.startswith("|") and inner.endswith("|")):
        return None
    cells = []
    buf = []
    i = 1
    end = len(inner) - 1
    while i < end:
        ch = inner[i]
        if ch == "\\" and i + 1 < end:
            nxt = inner[i + 1]
            if nxt == "|":
                buf.append("|")
                i += 2
                continue
            if nxt == "n":
                buf.append("\n")
                i += 2
                continue
            if nxt == "\\":
                buf.append("\\")
                i += 2
                continue
        if ch == "|":
            cells.append({"value": "".join(buf).strip()})
            buf = []
        else:
            buf.append(ch)
        i += 1
    cells.append({"value": "".join(buf).strip()})
    return {"cells": cells}


def parse_stdlib(source, path):
    lines = source.replace("\r\n", "\n").split("\n")
    i = 0
    n = len(lines)
    pending_tags = []
    feature = None
    current_rule = None
    current_container = None
    current_step = None
    current_examples = None
    desc_target = None

    def attach_child(child):
        if current_rule is not None:
            current_rule["children"].append(child)
        else:
            feature["children"].append(child)

    def flush_tags():
        nonlocal pending_tags
        t = pending_tags
        pending_tags = []
        return t

    while i < n:
        raw = lines[i]
        stripped = raw.strip()
        if not stripped:
            if desc_target is not None and desc_target.get("_desc_lines"):
                desc_target["_desc_lines"].append("")
            i += 1
            continue
        if stripped.startswith("#"):
            i += 1
            continue
        if stripped.startswith("@"):
            for tok in TAG_RE.findall(stripped):
                pending_tags.append({"name": tok})
            i += 1
            continue
        if stripped.startswith('"""') or stripped.startswith(BACKTICK3):
            if current_step is None:
                raise RenderError(f"{path}: invalid Gherkin: line {i + 1}: unexpected DocString")
            delim = stripped[:3]
            media = stripped[3:].strip()
            indent = len(raw) - len(raw.lstrip())
            i += 1
            body = []
            closed = False
            while i < n:
                if lines[i].strip() == delim:
                    closed = True
                    i += 1
                    break
                cur = lines[i]
                if len(cur) >= indent and cur[:indent].strip() == "":
                    body.append(cur[indent:])
                else:
                    body.append(cur.lstrip())
                i += 1
            if not closed:
                raise RenderError(f"{path}: invalid Gherkin: unterminated DocString")
            ds = {"content": "\n".join(body)}
            if media:
                ds["mediaType"] = media
            current_step["docString"] = ds
            desc_target = None
            continue
        if stripped.startswith("|") and stripped.endswith("|"):
            row = parse_table_row(raw)
            if current_examples is not None:
                if "tableHeader" not in current_examples:
                    current_examples["tableHeader"] = row
                else:
                    current_examples.setdefault("tableBody", []).append(row)
                desc_target = None
                i += 1
                continue
            if current_step is not None:
                current_step.setdefault("dataTable", {"rows": []})["rows"].append(row)
                desc_target = None
                i += 1
                continue
            raise RenderError(f"{path}: invalid Gherkin: line {i + 1}: unexpected table row")

        if stripped.startswith("Feature:"):
            if feature is not None:
                raise RenderError(f"{path}: invalid Gherkin: line {i + 1}: duplicate Feature")
            feature = {
                "keyword": "Feature",
                "name": stripped[len("Feature:"):].strip(),
                "tags": flush_tags(),
                "children": [],
                "_desc_lines": [],
            }
            desc_target = feature
            current_rule = None
            current_container = None
            current_step = None
            current_examples = None
            i += 1
            continue

        if feature is None:
            raise RenderError(f"{path}: invalid Gherkin: line {i + 1}: expected Feature, got {stripped!r}")

        if stripped.startswith("Rule:"):
            rule = {
                "keyword": "Rule",
                "name": stripped[len("Rule:"):].strip(),
                "tags": flush_tags(),
                "children": [],
                "_desc_lines": [],
            }
            feature["children"].append({"rule": rule})
            current_rule = rule
            current_container = None
            current_step = None
            current_examples = None
            desc_target = rule
            i += 1
            continue

        if stripped.startswith("Background:"):
            bg = {
                "keyword": "Background",
                "name": stripped[len("Background:"):].strip(),
                "steps": [],
                "_desc_lines": [],
            }
            attach_child({"background": bg})
            current_container = bg
            current_step = None
            current_examples = None
            desc_target = bg
            i += 1
            continue

        scen_kw = None
        for kw in ("Scenario Outline:", "Scenario Template:", "Scenario:", "Example:"):
            if stripped.startswith(kw):
                scen_kw = kw[:-1]
                break
        if scen_kw is not None:
            sc = {
                "keyword": scen_kw,
                "name": stripped[len(scen_kw) + 1:].strip(),
                "tags": flush_tags(),
                "steps": [],
                "examples": [],
                "_desc_lines": [],
            }
            attach_child({"scenario": sc})
            current_container = sc
            current_step = None
            current_examples = None
            desc_target = sc
            i += 1
            continue

        ex_kw = None
        for kw in ("Examples:", "Scenarios:"):
            if stripped.startswith(kw):
                ex_kw = kw[:-1]
                break
        if ex_kw is not None:
            if current_container is None or "examples" not in current_container:
                raise RenderError(f"{path}: invalid Gherkin: line {i + 1}: unexpected {ex_kw}")
            ex = {
                "keyword": ex_kw,
                "name": stripped[len(ex_kw) + 1:].strip(),
                "tags": flush_tags(),
                "_desc_lines": [],
            }
            current_container["examples"].append(ex)
            current_examples = ex
            current_step = None
            desc_target = ex
            i += 1
            continue

        sm = STEP_RE.match(stripped)
        if sm and current_container is not None:
            kw_tok = sm.group(1)
            step = {
                "keyword": kw_tok + " ",
                "text": sm.group(2).strip(),
            }
            current_container["steps"].append(step)
            current_step = step
            current_examples = None
            desc_target = None
            i += 1
            continue

        if desc_target is not None:
            desc_target["_desc_lines"].append(raw)
            i += 1
            continue

        raise RenderError(f"{path}: invalid Gherkin: line {i + 1}: unexpected line {stripped!r}")

    if feature is None:
        raise RenderError(f"{path}: no Feature found")

    def finalize_desc(node):
        dl = node.pop("_desc_lines", [])
        while dl and not dl[-1].strip():
            dl.pop()
        if dl:
            node["description"] = "\n".join(dl)
        for ch in node.get("children", []):
            for v in ch.values():
                finalize_desc(v)
        for ex in node.get("examples", []):
            finalize_desc(ex)

    finalize_desc(feature)
    return {"feature": feature}


def dedent(text):
    lines = text.split("\n")
    indents = [len(l) - len(l.lstrip()) for l in lines if l.strip()]
    cut = min(indents) if indents else 0
    return "\n".join(l[cut:] if l.strip() else "" for l in lines).strip("\n")


def cell(value):
    return value.replace("\\", "\\\\").replace("|", "\\|")


def table(rows):
    if not rows:
        return []
    width = max(len(r) for r in rows)
    padded = [list(r) + [""] * (width - len(r)) for r in rows]
    out = ["| " + " | ".join(cell(c) for c in padded[0]) + " |", "| " + " | ".join("---" for _ in range(width)) + " |"]
    out += ["| " + " | ".join(cell(c) for c in r) + " |" for r in padded[1:]]
    return out


def fence(content, info=""):
    longest = 0
    run = 0
    for ch in content:
        run = run + 1 if ch == BACKTICK else 0
        longest = max(longest, run)
    mark = BACKTICK * max(3, longest + 1)
    return [mark + info, *content.split("\n"), mark] if content else [mark + info, mark]


def tags_line(node):
    tags = [t["name"] for t in node.get("tags", [])]
    return [" ".join(f"{BACKTICK}{t}{BACKTICK}" for t in tags), ""] if tags else []


def description(node):
    text = dedent(node.get("description", ""))
    return [*text.split("\n"), ""] if text else []


def step_lines(step):
    keyword = step["keyword"].strip()
    if keyword == "*":
        keyword = "\\*"
    out = [f"- **{keyword}** {step['text']}".rstrip()]
    if "docString" in step:
        doc = step["docString"]
        out += ["", *["  " + l if l else "" for l in fence(doc["content"], doc.get("mediaType", ""))], ""]
    if "dataTable" in step:
        rows = [[c["value"] for c in r["cells"]] for r in step["dataTable"]["rows"]]
        out += ["", *["  " + l for l in table(rows)], ""]
    return out


def steps_block(node):
    out = []
    for s in node.get("steps", []):
        out += step_lines(s)
    return [*out, ""] if out else []


def heading(level, keyword, name):
    return f"{'#' * min(level, 6)} {keyword.strip()}: {name}".rstrip(": ") if not name else f"{'#' * min(level, 6)} {keyword.strip()}: {name}"


def scenario(node, level):
    out = [heading(level, node["keyword"], node["name"]), ""]
    out += tags_line(node)
    out += description(node)
    out += steps_block(node)
    for ex in node.get("examples", []):
        title = f"{ex['keyword'].strip()}: {ex['name']}" if ex.get("name") else ex["keyword"].strip()
        out += [f"{'#' * min(level + 1, 6)} {title}", ""]
        out += tags_line(ex)
        out += description(ex)
        rows = []
        if "tableHeader" in ex:
            rows.append([c["value"] for c in ex["tableHeader"]["cells"]])
        rows += [[c["value"] for c in r["cells"]] for r in ex.get("tableBody", [])]
        out += [*table(rows), ""] if rows else []
    return out


def children(nodes, level):
    out = []
    for child in nodes:
        if "background" in child:
            bg = child["background"]
            title = f"{bg['keyword'].strip()}: {bg['name']}" if bg.get("name") else bg["keyword"].strip()
            out += [f"{'#' * min(level, 6)} {title}", ""]
            out += description(bg)
            out += steps_block(bg)
        elif "scenario" in child:
            out += scenario(child["scenario"], level)
        elif "rule" in child:
            rule = child["rule"]
            out += [heading(level, rule["keyword"], rule["name"]), ""]
            out += tags_line(rule)
            out += description(rule)
            out += children(rule.get("children", []), level + 1)
    return out


def render(source, path):
    if HAS_OFFICIAL:
        try:
            doc = OfficialParser().parse(source)
        except CompositeParserException as e:
            detail = "; ".join(str(err).strip() for err in e.errors) if hasattr(e, "errors") else str(e).strip()
            raise RenderError(f"{path}: invalid Gherkin: {detail}") from None
    else:
        doc = parse_stdlib(source, path)
    if "feature" not in doc:
        raise RenderError(f"{path}: no Feature found")
    f = doc["feature"]
    out = [heading(1, f["keyword"], f["name"]), ""]
    out += tags_line(f)
    out += description(f)
    out += children(f.get("children", []), 2)
    body = "\n".join(out).rstrip("\n")
    while "\n\n\n" in body:
        body = body.replace("\n\n\n", "\n\n")
    return f"<!-- generated by render-features.py from {os.path.basename(path)}; do not edit -->\n\n{body}\n"


def collect(inputs):
    pairs = []
    for item in inputs:
        if os.path.isfile(item):
            if not item.endswith(".feature"):
                raise RenderError(f"{item}: not a .feature file")
            pairs.append((item, os.path.basename(item)))
        elif os.path.isdir(item):
            found = []
            for root, dirs, files in os.walk(item):
                dirs.sort()
                for name in sorted(files):
                    if name.endswith(".feature"):
                        full = os.path.join(root, name)
                        found.append((full, os.path.relpath(full, item)))
            if not found:
                raise RenderError(f"{item}: no .feature files found")
            pairs += found
        else:
            raise RenderError(f"{item}: no such file or directory")
    pairs.sort(key=lambda p: (p[1], p[0]))
    return pairs


def targets(pairs, output):
    result = []
    single_file = output is not None and (output.endswith(".md") or (os.path.exists(output) and os.path.isfile(output)))
    if single_file and len(pairs) != 1:
        raise RenderError(f"{output}: a .md output file needs exactly one .feature input, got {len(pairs)}")
    seen = {}
    for src, rel in pairs:
        if single_file:
            dst = output
        elif output is not None:
            dst = os.path.join(output, rel[: -len(".feature")] + ".md")
        else:
            dst = src[: -len(".feature")] + ".md"
        key = os.path.abspath(dst)
        if key in seen:
            raise RenderError(f"{dst}: two inputs map to the same output ({seen[key]} and {src})")
        seen[key] = src
        result.append((src, dst))
    return result


def main(argv):
    ap = argparse.ArgumentParser(prog="render-features.py", description="Render Gherkin .feature files to deterministic Markdown.")
    ap.add_argument("inputs", nargs="+", metavar="FEATURE_OR_DIR")
    ap.add_argument("--output", metavar="DIR_OR_MD")
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args(argv)
    try:
        plan = targets(collect(args.inputs), args.output)
        rendered = []
        for src, dst in plan:
            try:
                with open(src, encoding="utf-8") as fh:
                    source = fh.read()
            except (OSError, UnicodeDecodeError) as e:
                raise RenderError(f"{src}: cannot read: {e}") from None
            rendered.append((src, dst, render(source, src)))
    except RenderError as e:
        print(f"render-features: {e}", file=sys.stderr)
        return 1
    if args.check:
        bad = []
        for src, dst, text in rendered:
            if not os.path.exists(dst):
                bad.append(f"missing: {dst} (render of {src})")
                continue
            with open(dst, encoding="utf-8") as fh:
                if fh.read() != text:
                    bad.append(f"drifted: {dst} (differs from render of {src})")
        for line in bad:
            print(f"render-features: {line}", file=sys.stderr)
        if bad:
            print("render-features: rerun without --check to regenerate, then commit the result", file=sys.stderr)
            return 1
        return 0
    for src, dst, text in rendered:
        parent = os.path.dirname(dst)
        if parent:
            os.makedirs(parent, exist_ok=True)
        with open(dst, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

