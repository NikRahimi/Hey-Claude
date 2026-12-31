"""Finding music on Spotify, with no Spotify account or key needed.

A web search limited to open.spotify.com returns links that contain the IDs the
Spotify app needs to play something.
"""

import re

import anthropic

from . import config

_LINK = re.compile(
    r"https://open\.spotify\.com/(?:intl-[a-z-]+/)?"
    r"(track|album|artist|playlist)/([A-Za-z0-9]{22})(?![A-Za-z0-9])"
)


def link_to_uri(link: str) -> str | None:
    """https://open.spotify.com/track/ID becomes spotify:track:ID."""
    match = _LINK.match(link)
    return f"spotify:{match[1]}:{match[2]}" if match else None


def search(client: anthropic.Anthropic, query: str) -> dict[str, str]:
    """Return titles of matching music, keyed by Spotify URI, best first."""
    with client.beta.messages.stream(
        model=config.MODEL,
        max_tokens=16_000,
        system="Search the web once, using the user's message as the query.",
        messages=[{"role": "user", "content": query}],
        output_config={"effort": "low"},
        tools=[
            {
                "type": "web_search_20260318",
                "name": "web_search",
                "max_uses": 1,
                "allowed_domains": ["open.spotify.com"],
                "allowed_callers": ["direct"],
            }
        ],
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
    ) as stream:
        for event in stream:
            if (
                event.type == "content_block_stop"
                and event.content_block.type == "web_search_tool_result"
            ):
                # Stop here: only the links matter, not a written answer.
                return _music_in(event.content_block.content)
    return {}


def _music_in(results) -> dict[str, str]:
    found: dict[str, str] = {}
    if isinstance(results, list):  # anything else is a search error
        for result in results:
            uri = link_to_uri(result.url)
            if uri:
                found.setdefault(uri, result.title)
    return found
