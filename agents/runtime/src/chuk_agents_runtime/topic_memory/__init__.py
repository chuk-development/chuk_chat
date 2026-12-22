"""Topic memory: facts in Markdown files, one index over all of them.

The design and the contract are in docs/agents/TOPIC_MEMORY.md."""

from .adapters import build_topic_memory
from .engine import TopicMemory
from .types import (
    BadAnswer,
    Change,
    Claim,
    Decision,
    Embedder,
    Fact,
    IngestResult,
    Llm,
    Progress,
    Source,
    TopicDetail,
    TopicInfo,
    TopicMemoryError,
    UpkeepResult,
)

__all__ = [
    "BadAnswer", "Change", "Claim", "Decision", "Embedder", "Fact", "IngestResult", "Llm", "Progress",
    "Source", "TopicDetail", "TopicInfo", "TopicMemory", "TopicMemoryError", "UpkeepResult",
    "build_topic_memory",
]
