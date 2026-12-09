#!/usr/bin/env python3
"""Replace every nested Rojo project under a directory with the folder it points at.

`wally package` rewrites the `name` of every `default.project.json` it packs to the
package's name, nested ones included. A nested project is named for the instance it
builds (`pkg/Z` builds `Z`), so in the packed copy that instance came out named
`forge-vfx`, the module's require of `pkg/Z` found nothing, and every modifier queue
was dropped. The release .rbxm was built before wally touched the files, so only the
wally package was wrong.

With no nested project file left there is nothing for wally to rename: a project
`{ "name": "Z", "tree": { "$path": "src" } }` in `pkg/Z` becomes the folder `pkg/Z`
holding what `pkg/Z/src` held, which Rojo builds as the same instance tree.

Usage: flatten_nested_projects.py <directory>

Exits 1, changing nothing further, on a nested project it cannot flatten without
changing what Rojo builds: one that does more than point at one folder, or one whose
name is not its folder's name.
"""

import json
import shutil
import sys
from pathlib import Path

PROJECT = "default.project.json"
KEPT = ("LICENSE", "LICENSE.md", "LICENSE.txt")


def fail(message: str) -> None:
    print(f"::error::{message}", file=sys.stderr)
    sys.exit(1)


def flatten(project_file: Path) -> None:
    folder = project_file.parent
    project = json.loads(project_file.read_text())

    extra = set(project) - {"name", "tree"}
    if extra:
        fail(f"{project_file}: cannot flatten a project that sets {sorted(extra)}")

    tree = project.get("tree")
    if not isinstance(tree, dict) or set(tree) != {"$path"} or not isinstance(tree["$path"], str):
        fail(f"{project_file}: cannot flatten a project whose tree is more than one $path")

    name = project.get("name", folder.name)
    if name != folder.name:
        fail(f"{project_file}: project name {name!r} is not its folder's name {folder.name!r}")

    source = (folder / tree["$path"]).resolve()
    if not source.is_dir() or folder.resolve() not in source.parents:
        fail(f"{project_file}: $path {tree['$path']!r} is not a folder inside the project")

    staged = folder.with_name(folder.name + ".flattening")
    shutil.move(str(source), str(staged))
    for kept in KEPT:
        if (folder / kept).is_file() and not (staged / kept).exists():
            shutil.copy2(folder / kept, staged / kept)
    shutil.rmtree(folder)
    staged.rename(folder)
    print(f"flattened {folder} (was a project pointing at {tree['$path']})")


def main() -> None:
    if len(sys.argv) != 2:
        fail("usage: flatten_nested_projects.py <directory>")

    root = Path(sys.argv[1])
    if not root.is_dir():
        fail(f"{root} is not a directory")

    # shallowest first: flattening a project removes any project nested in the part
    # of it that Rojo never built
    for project_file in sorted(root.rglob(PROJECT), key=lambda p: len(p.parts)):
        if project_file.exists():
            flatten(project_file)

    left = sorted(root.rglob(PROJECT))
    if left:
        fail(f"nested project files are still there: {', '.join(map(str, left))}")


if __name__ == "__main__":
    main()
