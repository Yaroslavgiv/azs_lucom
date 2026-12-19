from uuid import UUID, uuid5

# Fixed namespace; do not change once any migration has been used.
LEGACY_NAMESPACE = UUID("5fd908bb-ffbf-45f6-8f78-353f173ca1b9")


def legacy_identity(source_namespace: str, entity_type: str, key: str) -> UUID:
    """Stable UUID for an independently identified source and legacy key."""
    parts = (source_namespace, entity_type, key)
    if any(not part or not part.strip() for part in parts):
        raise ValueError("Source, entity type and key are required")
    # Length prefixes avoid collisions when source keys contain separators.
    canonical = "".join(f"{len(part)}:{part}" for part in parts)
    return uuid5(LEGACY_NAMESPACE, canonical)
