"""Découpe sans perte les Excel Weather Underground : un fichier CSV par feuille.

Pourquoi : chaque Excel contient une feuille par jour, et le nom de la feuille (ex. « 011024 ») est la
seule trace de la date. Le connecteur File d'Airbyte enchaîne les feuilles sans garder leur nom, et le
connecteur S3 ne lit pas l'Excel. Chaque feuille est donc écrite dans son propre CSV :

    <sortie>/<nom du fichier Excel>/<nom de la feuille>.csv

Le chemin du CSV garde ainsi le fichier d'origine et la feuille (donc la station et la date), et
Airbyte l'enregistre avec chaque ligne.

Rien n'est interprété ni converti : même en-tête, mêmes colonnes, mêmes valeurs, unités, espaces
insécables et symboles compris. Seules exceptions, sans perte d'information :
  - les lignes entièrement vides (la ligne de séparation sous l'en-tête) ne sont pas recopiées ;
  - une heure Excel est écrite « HH:MM:SS », un nombre tel que stocké (ex. « 0 »).

Après écriture, chaque CSV est relu et comparé cellule par cellule à sa feuille d'origine.

Usage (depuis la racine du projet) :
    python scripts/split_wunderground_excel.py
    python scripts/split_wunderground_excel.py --source sources/weather_underground --sortie <dossier>
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import sys
from pathlib import Path

from openpyxl import load_workbook

PROJET = Path(__file__).resolve().parent.parent
SOURCE_DEFAUT = PROJET / "sources" / "weather_underground"
SORTIE_DEFAUT = SOURCE_DEFAUT / "par_feuille"


def en_texte(valeur: object) -> str:
    """Écrit une valeur de cellule en texte, sans l'interpréter."""
    if valeur is None:
        return ""
    if isinstance(valeur, dt.datetime):
        return valeur.isoformat(sep=" ")
    if isinstance(valeur, (dt.date, dt.time)):
        return valeur.isoformat()
    return str(valeur)


def est_vide(ligne: list[str]) -> bool:
    return all(cellule.strip() == "" for cellule in ligne)


def decouper(fichier: Path, sortie: Path) -> list[dict]:
    """Écrit un CSV par feuille de `fichier` et renvoie le bilan de chaque feuille."""
    classeur = load_workbook(fichier, data_only=True)
    dossier = sortie / fichier.stem
    dossier.mkdir(parents=True, exist_ok=True)
    bilans = []
    for feuille in classeur.worksheets:
        lignes = [[en_texte(v) for v in ligne] for ligne in feuille.iter_rows(values_only=True)]
        if not lignes or est_vide(lignes[0]):
            raise ValueError(f"{fichier.name} / {feuille.title} : pas de ligne d'en-tête")
        entete, corps = lignes[0], lignes[1:]
        donnees = [ligne for ligne in corps if not est_vide(ligne)]

        chemin = dossier / f"{feuille.title}.csv"
        with chemin.open("w", encoding="utf-8", newline="") as f:
            csv.writer(f, lineterminator="\n").writerows([entete, *donnees])

        with chemin.open(encoding="utf-8", newline="") as f:
            relu = list(csv.reader(f))
        if relu != [entete, *donnees]:
            raise ValueError(f"{chemin} : le CSV relu ne correspond pas à la feuille d'origine")

        bilans.append({
            "fichier": fichier.name,
            "feuille": feuille.title,
            "colonnes": len(entete),
            "lignes": len(donnees),
            "lignes_vides_omises": len(corps) - len(donnees),
            "csv": chemin,
        })
    classeur.close()
    return bilans


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source", type=Path, default=SOURCE_DEFAUT, help="dossier des fichiers .xlsx")
    parser.add_argument("--sortie", type=Path, default=SORTIE_DEFAUT, help="dossier des CSV produits")
    args = parser.parse_args()

    fichiers = sorted(p for p in args.source.glob("*.xlsx") if not p.name.startswith("~$"))
    if not fichiers:
        print(f"Aucun fichier .xlsx dans {args.source}", file=sys.stderr)
        return 1

    bilans = [b for fichier in fichiers for b in decouper(fichier, args.sortie)]

    print(f"{'Fichier':<46} {'Feuille':<8} {'Col.':>4} {'Lignes':>6} {'Vides omises':>12}")
    for b in bilans:
        print(f"{b['fichier']:<46} {b['feuille']:<8} {b['colonnes']:>4} {b['lignes']:>6} {b['lignes_vides_omises']:>12}")
    total = sum(b["lignes"] for b in bilans)
    print(f"\n{len(bilans)} CSV écrits dans {args.sortie}, {total} lignes de données, "
          "chaque CSV relu et identique à sa feuille.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
