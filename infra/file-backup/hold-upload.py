"""CI probe that holds the real multipart upload before S3 completion."""

import runpy
import time
from pathlib import Path

from botocore.client import BaseClient

original = BaseClient._make_api_call


def pause_before_completion(self, name, params):
    if name == "CompleteMultipartUpload":
        Path("/work/campus-upload-ready").touch()
        time.sleep(300)
        raise RuntimeError("Smoke drill did not interrupt the upload")
    return original(self, name, params)


BaseClient._make_api_call = pause_before_completion
runpy.run_path(str(Path(__file__).with_name("campus-files.py")), run_name="__main__")
