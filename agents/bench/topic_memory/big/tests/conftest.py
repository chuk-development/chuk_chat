import os
import shutil
import sys
import uuid
from pathlib import Path

import pytest

#: Test against a frozen engine while somebody works on the one in the tree.
if engine := os.environ.get("TOPIC_MEMORY_ENGINE"):
    sys.path.insert(0, str(Path(engine).resolve()))

SCRATCH = Path(__file__).parents[3] / "_scratch" / "big" / "tests"


@pytest.fixture
def tmp_path():
    """Test files stay in the ignored folder, not in /tmp."""
    folder = SCRATCH / uuid.uuid4().hex
    folder.mkdir(parents=True)
    yield folder
    shutil.rmtree(folder, ignore_errors=True)
