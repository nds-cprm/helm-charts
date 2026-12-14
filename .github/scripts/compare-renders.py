#!/usr/bin/env python3
"""Compara semanticamente dois diretórios gerados por render-scenarios.sh.

Uso: compare-renders.py <dir-antes> <dir-depois>

Ignora a anotação "rollme" (aleatória) e o label "helm.sh/chart" (muda com o
bump de versão). Sai com código 1 se algum cenário diferir.
"""
import os
import sys

import yaml

IGNORED = {"rollme", "helm.sh/chart"}


def clean(obj):
    if isinstance(obj, dict):
        return {k: clean(v) for k, v in obj.items()
                if not (k in IGNORED and isinstance(v, str))}
    if isinstance(obj, list):
        return [clean(x) for x in obj]
    return obj


def load(path):
    docs = {}
    with open(path) as fh:
        for doc in yaml.safe_load_all(fh):
            if doc:
                docs[(doc["kind"], doc["metadata"]["name"])] = clean(doc)
    return docs


def diff(a, b, path=""):
    if type(a) is not type(b) or not isinstance(a, (dict, list)):
        if a != b:
            print(f"    {path}: {a!r} -> {b!r}")
        return
    if isinstance(a, dict):
        for k in sorted(set(a) | set(b), key=str):
            diff(a.get(k, "<ausente>"), b.get(k, "<ausente>"), f"{path}.{k}")
    else:
        if len(a) != len(b):
            print(f"    {path}: tamanho {len(a)} -> {len(b)}")
        for i, (x, y) in enumerate(zip(a, b)):
            diff(x, y, f"{path}[{i}]")


def main():
    before, after = sys.argv[1:3]
    failed = False
    for name in sorted(set(os.listdir(before)) | set(os.listdir(after))):
        pa, pb = os.path.join(before, name), os.path.join(after, name)
        if not (os.path.exists(pa) and os.path.exists(pb)):
            print(f"{name}: existe só em um dos lados")
            failed = True
            continue
        a, b = load(pa), load(pb)
        if a == b:
            print(f"{name}: IDÊNTICO ({len(a)} objetos)")
            continue
        failed = True
        print(f"{name}: DIFERENTE")
        for key in sorted(set(a) | set(b)):
            if a.get(key) != b.get(key):
                print(f"  {key}")
                diff(a.get(key), b.get(key))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
