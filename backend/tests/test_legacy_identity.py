from azs.application.legacy_identity import legacy_identity


def test_stable_and_source_isolated():
    first = legacy_identity("device-a", "requests", "1")
    assert first == legacy_identity("device-a", "requests", "1")
    assert first != legacy_identity("device-b", "requests", "1")
    assert first != legacy_identity("device-a", "equipment", "1")
    assert first.version == 5


def test_composite_key_is_unambiguous():
    assert legacy_identity("a:b", "c", "d") != legacy_identity("a", "b:c", "d")
