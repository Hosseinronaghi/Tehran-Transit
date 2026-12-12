"""Reject a release if Android identity, signing or version continuity fails."""
from pathlib import Path
import re
import subprocess
import sys


def identity(badging, certificate):
    package = re.search(r"^package: name='([^']+)' versionCode='([0-9]+)'", badging, re.M)
    signers = set(re.findall(
        r"^(?:Signer #\d+|V\d+ Signer:) certificate SHA-256 digest: ([0-9a-fA-F]{64})$",
        certificate, re.M))
    if not package or len(signers) != 1:
        raise ValueError("Missing Android package or ambiguous signing certificate")
    return package[1], int(package[2]), signers.pop().lower()


def verify(old, new):
    if old[0] != new[0] or old[2] != new[2] or new[1] <= old[1]:
        raise ValueError("Android package, certificate or versionCode prevents upgrade")


def inspect(tools, apk):
    badging = subprocess.check_output([tools / 'aapt', 'dump', 'badging', apk], text=True)
    cert = subprocess.check_output([tools / 'apksigner', 'verify', '--print-certs', apk], text=True)
    return identity(badging, cert)


if __name__ == '__main__':
    folder, previous, candidate = map(Path, sys.argv[1:])
    verify(inspect(folder, previous), inspect(folder, candidate))
    print("Android package and signing certificate match, versionCode increased.")
