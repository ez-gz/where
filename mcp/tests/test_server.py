import asyncio
import json
import stat
from collections.abc import Sequence
from pathlib import Path

import pytest
from mcp import Client

from where_mcp.main import build_server


def test_mcp_tools_and_private_shortcut_round_trip() -> None:
    files: list[Path] = []

    async def runner(argv: Sequence[str]) -> int:
        assert argv[:4] == ["/usr/bin/shortcuts", "run", "Where MCP", "--input-path"]
        assert argv[5] == "--output-path"
        assert argv[7:] == ["--output-type", "public.plain-text"]
        source, destination = Path(argv[4]), Path(argv[6])
        files.extend([source, destination])
        assert all(stat.S_IMODE(path.stat().st_mode) == 0o600 for path in files)
        assert json.loads(source.read_text()) == {
            "version": 1,
            "operation": "search_items",
            "arguments": {"query": "Têst"},
            "allowLocalOnly": False,
        }
        destination.write_text('{"version":1,"store":"cloudkit_configured","items":[]}')
        return 0

    async def check() -> None:
        async with Client(build_server(runner=runner)) as client:
            result = await client.list_tools()
            assert {
                tool.name: tool.annotations.read_only_hint for tool in result.tools
            } == {
                "list_items": True,
                "search_items": True,
                "get_item": True,
                "create_item": False,
                "move_item": False,
                "list_places": True,
                "list_spots": True,
            }
            annotations = {tool.name: tool.annotations for tool in result.tools}
            assert annotations["move_item"].destructive_hint is True
            assert annotations["move_item"].idempotent_hint is False
            assert annotations["create_item"].destructive_hint is False
            invalid = await client.call_tool("get_item", {"itemId": "invalid"})
            assert invalid.is_error
            assert invalid.structured_content["error"]["code"] == "invalid_arguments"
            valid = await client.call_tool("search_items", {"query": "Têst"})
            assert not valid.is_error
            assert valid.structured_content["items"] == []
            assert json.loads(valid.content[0].text) == valid.structured_content

    asyncio.run(check())
    assert len(files) == 2 and all(not path.exists() for path in files)


@pytest.mark.parametrize(
    ("status", "output", "code"),
    [
        (1, "", "shortcut_error"),
        (0, "no JSON", "shortcut_error"),
        (0, '{"version":2}', "shortcut_error"),
        (0, '{"version":1,"store":"local_only","items":[]}', "shortcut_error"),
        (0, '{"version":1,"error":{"code":"not_found","message":"Missing"}}', "not_found"),
    ],
)
def test_shortcut_failures_surface_as_mcp_errors(status: int, output: str, code: str) -> None:
    async def runner(argv: Sequence[str]) -> int:
        Path(argv[6]).write_text(output)
        return status

    async def check() -> None:
        async with Client(build_server(runner=runner)) as client:
            result = await client.call_tool("list_items", {})
            assert result.is_error
            assert result.structured_content["error"]["code"] == code

    asyncio.run(check())


def test_local_opt_in_is_forwarded() -> None:
    async def runner(argv: Sequence[str]) -> int:
        request = json.loads(Path(argv[4]).read_text())
        assert request["allowLocalOnly"] is True
        Path(argv[6]).write_text('{"version":1,"store":"local_only","places":[]}')
        return 0

    async def check() -> None:
        async with Client(build_server(runner=runner, allow_local_only=True)) as client:
            result = await client.call_tool("list_places", {})
            assert not result.is_error
            assert result.structured_content["store"] == "local_only"

    asyncio.run(check())
