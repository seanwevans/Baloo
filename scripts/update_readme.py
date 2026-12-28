#!/usr/bin/env python3
"""Update README.md progress and catalog from Baloo.json.

An entry can have a "missing" text, which says what the program lacks. It is
then shown as partial, and listed after the catalog.
"""
import json
import re
from pathlib import Path


def status_of(entry: dict[str, object]) -> str:
    if not entry["isDone"]:
        return "⛔️ Pending"
    return "🟡 Partial" if entry.get("missing") else "✅ Done"


def catalog_entry_line(entry: dict[str, object], src_dir: Path) -> str:
    name = str(entry["name"])
    asm_path = src_dir / f"{name}.asm"
    emoji = str(entry["glyph"])
    status = status_of(entry)
    description = str(entry["description"])

    if asm_path.exists():
        name_rendered = f"[`{name}`](src/{name}.asm)"
        source_rendered = f"[`src/{name}.asm`](src/{name}.asm)"
    else:
        name_rendered = f"`{name}`"
        source_rendered = "—"

    return f"| {emoji} | {name_rendered} | {description} | {status} | {source_rendered} |"


def missing_section(data: list[dict[str, object]]) -> list[str]:
    missing = [f"- `{entry['name']}`: {entry['missing']}" for entry in data if entry.get("missing")]
    if not missing:
        return [
            "Done does not mean that every option of the GNU program is there: the comment at the",
            "top of each source file says what is.",
            "",
        ]
    return [
        "### What is missing",
        "",
        "These programs are partial: something is missing that POSIX asks for or, for",
        "programs that are not in POSIX, that GNU has. The others can still lack less common",
        "options. The comment at the top of each source file says what is there.",
        "",
        *missing,
        "",
    ]


def main() -> None:
    repo_root = Path(__file__).resolve().parents[1]
    json_path = repo_root / "Baloo.json"
    readme_path = repo_root / "README.md"
    src_dir = repo_root / "src"

    data = json.loads(json_path.read_text())
    total = len(data)
    done = sum(1 for entry in data if entry.get("isDone") and not entry.get("missing"))
    partial = sum(1 for entry in data if entry.get("isDone") and entry.get("missing"))

    progress_badge = (
        "![Progress](https://img.shields.io/badge/progress-"
        f"{done}%20done%2C%20{partial}%20partial%20of%20{total}-brightgreen)"
    )

    lines = readme_path.read_text().splitlines()

    # Update progress badge line
    for idx, line in enumerate(lines):
        if "![Progress](" in line:
            lines[idx] = re.sub(r"!\[Progress\]\([^)]*\)", lambda _: progress_badge, line)
            break
    else:
        raise RuntimeError("Failed to locate progress badge in README")

    # Locate catalog section
    start = end = None
    for i, line in enumerate(lines):
        if line.strip() == "## Catalog":
            start = i + 1
            continue
        if start is not None and line.startswith("## "):
            end = i
            break
    if start is None or end is None:
        raise RuntimeError("Failed to locate catalog section in README")

    catalog_lines = [
        "",
        "| Emoji | Name | Description | Status | Source |",
        "| :---: | --- | --- | :---: | --- |",
        *[catalog_entry_line(entry, src_dir) for entry in data],
        "",
        *missing_section(data),
    ]

    lines[start:end] = catalog_lines
    readme_path.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
