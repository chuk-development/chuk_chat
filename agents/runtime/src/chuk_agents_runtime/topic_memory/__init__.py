"""Topic memory: facts in Markdown files, one index over all of them.

The design and the contract are in docs/agents/TOPIC_MEMORY.md."""

from .adapters import build_topic_memory
from .engine import TopicMemory
from .types import (
    BadAnswer,
    CallRefused,
    Change,
    Claim,
    ClaimFilter,
    Decision,
    Embedder,
    Fact,
    IngestResult,
    Llm,
    Progress,
    RouteDown,
    Source,
    StoredSource,
    TopicDetail,
    TopicInfo,
    TopicMemoryError,
    UpkeepResult,
)

__all__ = [
    "BadAnswer", "CallRefused", "Change", "Claim", "ClaimFilter", "Decision", "Embedder", "Fact", "IngestResult", "Llm", "Progress",
    "RouteDown", "Source", "StoredSource", "TopicDetail", "TopicInfo", "TopicMemory", "TopicMemoryError", "UpkeepResult",
    "build_topic_memory",
]
