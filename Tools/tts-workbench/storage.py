"""Disk use of the mlx-audio voices in the Hugging Face cache."""

import os
import shutil
from pathlib import Path

from catalog import MODELS, MODELS_BY_ID, BadRequest


def hub_cache():
    if os.environ.get("HF_HUB_CACHE"):
        return Path(os.environ["HF_HUB_CACHE"]).expanduser()
    return Path(os.environ.get("HF_HOME", "~/.cache/huggingface")).expanduser() / "hub"


def repo_folder(repo):
    return hub_cache() / ("models--" + repo.replace("/", "--"))


def folder_bytes(folder):
    """Counts real files once; snapshot entries are symlinks into blobs/."""
    total = 0
    for root, _, files in os.walk(folder):
        for name in files:
            path = os.path.join(root, name)
            if not os.path.islink(path):
                try:
                    total += os.path.getsize(path)
                except OSError:
                    pass
    return total


def list_downloads():
    downloads = []
    for model in MODELS:
        if model["engine"] != "mlx-audio":
            continue
        folder = repo_folder(model["repo"])
        if folder.is_dir():
            downloads.append({"model": model["id"], "name": model["name"], "repo": model["repo"],
                              "bytes": folder_bytes(folder)})
    return {"cache": str(hub_cache()), "downloads": downloads}


def delete_download(model_id):
    model = MODELS_BY_ID.get(model_id)
    if not model or model["engine"] != "mlx-audio":
        raise BadRequest("Only mlx-audio voices can be deleted here")
    folder = repo_folder(model["repo"])
    if folder.is_dir():
        shutil.rmtree(str(folder))
    return {"deleted": model_id}
