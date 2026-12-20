#!.venv/bin/python3
"""Prepare release metadata from the two packaged images before publishing."""

import json
import os
from pathlib import Path
from zipfile import ZipFile


def write_release_metadata(build: Path, version: str, name: str, published_at: str) -> None:
    release_url = f"https://github.com/Pioreactor/CustoPiZer/releases/download/{version}"
    sizes = {}
    assets = []
    for role in ("leader_worker", "leader"):
        image = f"pioreactor_{role}.img"
        archive = build / f"pioreactor_{role}.zip"
        with ZipFile(archive) as package:
            image_size = package.getinfo(image).file_size
        if not (build / f"{image}.md5").stat().st_size:
            raise ValueError(f"Empty MD5 file for {image}")
        sha256 = (build / f"{image}.sha256").read_text().split()[0]
        sizes[role] = {"zip": archive.name, "size_bytes": image_size}
        assets.append(
            {
                "name": archive.name,
                "browser_download_url": f"{release_url}/{archive.name}",
                "size": archive.stat().st_size,
                "extract_size": image_size,
                "extract_sha256": sha256,
            }
        )

    manifest = {
        "tag_name": version,
        "name": name,
        "published_at": published_at,
        "draft": False,
        "prerelease": "rc" in version,
        "assets": assets,
    }
    (build / "image-sizes.json").write_text(json.dumps(sizes, indent=2) + "\n")
    (build / "release-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    write_release_metadata(
        Path("build"),
        os.environ["PIOREACTOR_VERSION"],
        os.environ["RELEASE_NAME"],
        os.environ["RELEASE_PUBLISHED_AT"],
    )
