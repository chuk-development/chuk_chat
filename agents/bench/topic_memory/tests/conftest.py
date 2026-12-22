import shutil
import uuid
from pathlib import Path

import pytest

SCRATCH = Path(__file__).parents[1] / "results" / "test-scratch"


@pytest.fixture
def tmp_path():
    """Test files stay in the ignored results folder, not in /tmp."""
    folder = SCRATCH / uuid.uuid4().hex
    folder.mkdir(parents=True)
    yield folder
    shutil.rmtree(folder, ignore_errors=True)
