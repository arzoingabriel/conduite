"""Remplace le corps d'une fonction/propriété Swift (repérée par le début de sa déclaration) par un nouveau texte.
Usage : python swiftedit.py fichier.swift "début de déclaration" fichier_nouveau_texte
"""
import sys


def main():
    path, signature, new_path = sys.argv[1], sys.argv[2], sys.argv[3]
    src = open(path, encoding="utf-8", newline="").read()
    eol = "\r\n" if "\r\n" in src else "\n"
    src = src.replace("\r\n", "\n")
    new = open(new_path, encoding="utf-8").read().replace("\r\n", "\n").rstrip("\n")

    start = src.index(signature)
    line_start = src.rfind("\n", 0, start) + 1
    # Remonte aux commentaires/attributs qui précèdent directement la déclaration.
    brace = src.index("{", start)
    depth, i = 0, brace
    while i < len(src):
        ch = src[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                break
        i += 1
    end = i + 1
    out = src[:line_start] + new + src[end:]
    open(path, "w", encoding="utf-8", newline="").write(out.replace("\n", eol))
    print("OK", path, signature)


main()
