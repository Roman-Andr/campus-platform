from campus.modules.chat.shared_links import display_chat_links


def test_display_links_ignore_suffix_credentials_and_non_http() -> None:
    text = (
        "https://Example.invalid/class?secret=abc#notes, "
        "https://name:password@example.invalid/private "
        "javascript://example.invalid/nope "
        "ftp://example.invalid/nope "
        "https://example.invalid:bad/nope "
        "http://example.invalid:8000/keep."
    )
    assert display_chat_links(text) == (
        "https://Example.invalid/class",
        "http://example.invalid:8000/keep",
    )
    assert display_chat_links(text, "EXAMPLE.invalid/CLASS") == (
        "https://Example.invalid/class",
    )
    assert display_chat_links(text, "secret=abc") == ()


def test_display_links_preserve_text_order_bound_size_and_deduplicate() -> None:
    text = "https://example.invalid/ " * 3 + " ".join(
        f"https://example.invalid/{index}" for index in range(10)
    )
    result = display_chat_links(text)
    assert result == (
        "https://example.invalid/",
        *(f"https://example.invalid/{index}" for index in range(7)),
    )
    assert display_chat_links("https://example.invalid/" + "a" * 2100) == ()


def test_display_links_reject_bidi_and_hidden_formatting_but_keep_unicode() -> None:
    assert display_chat_links(
        "https://links.invalid/doc\u202egpj https://links.invalid/hidden\u200b "
        "https://links.invalid/расписание?q=private"
    ) == ("https://links.invalid/расписание",)
