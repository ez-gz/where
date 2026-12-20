import argparse
import asyncio
import contextlib
import json
import tempfile
from collections.abc import Awaitable, Callable, Sequence
from pathlib import Path
from typing import Any

from jsonschema import FormatChecker, ValidationError, validate
from mcp import types
from mcp.server.lowlevel import Server
from mcp.server.stdio import stdio_server

VERSION = "0.1.0"
SHORTCUT_NAME = "Where MCP"
SHORTCUT_TIMEOUT = 25
UUID = {"type": "string", "format": "uuid"}
TEXT = {"type": "string", "minLength": 1}
PAGE = {
    "limit": {"type": "integer", "minimum": 1, "maximum": 100, "default": 50},
    "offset": {"type": "integer", "minimum": 0, "default": 0},
}
Runner = Callable[[Sequence[str]], Awaitable[int]]


def tool(
    name: str,
    description: str,
    properties: dict[str, Any],
    required: Sequence[str] = (),
    *,
    read_only: bool = True,
    destructive: bool = False,
    idempotent: bool | None = None,
    extra_schema: dict[str, Any] | None = None,
) -> types.Tool:
    return types.Tool(
        name=name,
        description=description,
        input_schema={
            "type": "object",
            "properties": properties,
            "required": list(required),
            "additionalProperties": False,
            **(extra_schema or {}),
        },
        annotations=types.ToolAnnotations(
            read_only_hint=read_only,
            destructive_hint=destructive,
            idempotent_hint=idempotent,
            open_world_hint=False,
        ),
    )


TOOLS = {
    t.name: t
    for t in [
        tool(
            "list_items",
            "List inventory items, optionally at a place. Use nextOffset for the next page.",
            {**PAGE, "placeId": UUID},
        ),
        tool(
            "search_items",
            "Search item names and notes, optionally at a place. Use nextOffset to page.",
            {"query": TEXT, **PAGE, "placeId": UUID},
            ["query"],
        ),
        tool("get_item", "Find an item and its location by UUID.", {"itemId": UUID}, ["itemId"]),
        tool(
            "create_item",
            "Record a new item, optionally at an existing place or spot. "
            "Call once per intended new item. A spot implies its parent place.",
            {
                "name": TEXT,
                "category": {
                    "type": "string",
                    "description": "Where category raw value, e.g. shirts, socks, shoes, "
                    "otherClothing (default), or thing.",
                },
                "quantity": {"type": "integer", "minimum": 1, "default": 1},
                "notes": {"type": "string"},
                "placeId": UUID,
                "spotId": UUID,
            },
            ["name"],
            read_only=False,
        ),
        tool(
            "move_item",
            "Move an existing item to a place or spot. A spot implies its parent place. "
            "Providing a place without a spot clears the previous spot.",
            {"itemId": UUID, "placeId": UUID, "spotId": UUID},
            ["itemId"],
            read_only=False,
            destructive=True,
            idempotent=False,
            extra_schema={"anyOf": [{"required": ["placeId"]}, {"required": ["spotId"]}]},
        ),
        tool("list_places", "List places with their UUIDs.", {}),
        tool("list_spots", "List spots with their UUIDs and parent places.", {"placeId": UUID}),
    ]
}
RESULT_KEYS = {
    "list_items": "items",
    "search_items": "items",
    "get_item": "item",
    "create_item": "item",
    "move_item": "item",
    "list_places": "places",
    "list_spots": "spots",
}


class ShortcutError(Exception):
    pass


async def run_shortcut(argv: Sequence[str]) -> int:
    try:
        process = await asyncio.create_subprocess_exec(
            *argv,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.DEVNULL,
        )
    except OSError:
        raise ShortcutError("Could not start /usr/bin/shortcuts. Run where-mcp on macOS.") from None
    try:
        return await asyncio.wait_for(process.wait(), timeout=SHORTCUT_TIMEOUT)
    except (TimeoutError, asyncio.CancelledError) as error:
        with contextlib.suppress(ProcessLookupError):
            process.kill()
        await process.wait()
        if isinstance(error, TimeoutError):
            raise ShortcutError(
                "Where MCP Shortcut timed out; check for a macOS permission prompt. "
                "For a write, check inventory before retrying."
            ) from None
        raise


async def invoke_shortcut(
    operation: str,
    arguments: dict[str, Any],
    *,
    runner: Runner,
    allow_local_only: bool,
) -> dict[str, Any]:
    request = {
        "version": 1,
        "operation": operation,
        "arguments": arguments,
        "allowLocalOnly": allow_local_only,
    }
    with tempfile.TemporaryDirectory(prefix="where-mcp-") as temp:
        input_path = Path(temp) / "request.json"
        output_path = Path(temp) / "response.txt"
        for path in (input_path, output_path):
            path.touch(mode=0o600)
        input_path.write_text(json.dumps(request, ensure_ascii=False), encoding="utf-8")
        status = await runner(
            [
                "/usr/bin/shortcuts", "run", SHORTCUT_NAME,
                "--input-path", str(input_path), "--output-path", str(output_path),
                "--output-type", "public.plain-text",
            ]
        )
        if status != 0:
            raise ShortcutError(
                "Where MCP Shortcut failed. Check the Shortcut setup and local permissions. "
                "For a write, check inventory before retrying."
            )
        try:
            result = json.loads(output_path.read_text(encoding="utf-8"))
        except (OSError, UnicodeError, ValueError):
            raise ShortcutError("Where MCP Shortcut did not return readable JSON.") from None
    if (
        not isinstance(result, dict)
        or type(result.get("version")) is not int
        or result["version"] != 1
    ):
        raise ShortcutError("Where MCP Shortcut returned an incompatible response.")
    if "error" in result:
        problem = result["error"]
        if (
            not isinstance(problem, dict)
            or not isinstance(problem.get("code"), str)
            or not isinstance(problem.get("message"), str)
        ):
            raise ShortcutError("Where MCP Shortcut returned an invalid error response.")
    else:
        key = RESULT_KEYS[operation]
        expected_type = dict if key == "item" else list
        if result.get("store") not in ("cloudkit_configured", "local_only") or not isinstance(
            result.get(key), expected_type
        ):
            raise ShortcutError("Where MCP Shortcut did not return the requested result.")
        if result["store"] == "local_only" and not allow_local_only:
            raise ShortcutError("Where is using an unsynced local-only inventory.")
    return result


def build_server(*, runner: Runner = run_shortcut, allow_local_only: bool = False) -> Server:
    async def on_list_tools(_context: Any, _params: Any) -> types.ListToolsResult:
        return types.ListToolsResult(tools=list(TOOLS.values()))

    async def on_call_tool(
        _context: Any, params: types.CallToolRequestParams
    ) -> types.CallToolResult:
        definition = TOOLS.get(params.name)
        arguments = params.arguments or {}
        try:
            if definition is None:
                raise ShortcutError("Unknown where tool.")
            validate(arguments, definition.input_schema, format_checker=FormatChecker())
            result = await invoke_shortcut(
                params.name, arguments, runner=runner, allow_local_only=allow_local_only
            )
        except ValidationError:
            result = {
                "error": {"code": "invalid_arguments", "message": "Check the tool arguments."}
            }
        except ShortcutError as error:
            result = {"error": {"code": "shortcut_error", "message": str(error)}}
        return types.CallToolResult(
            content=[types.TextContent(type="text", text=json.dumps(result, ensure_ascii=False))],
            structured_content=result,
            is_error="error" in result,
        )

    return Server(
        "where-mcp", version=VERSION, on_list_tools=on_list_tools, on_call_tool=on_call_tool
    )


async def run_stdio(*, allow_local_only: bool) -> None:
    server = build_server(allow_local_only=allow_local_only)
    async with stdio_server() as (reader, writer):
        await server.run(reader, writer, server.create_initialization_options())


def main() -> None:
    parser = argparse.ArgumentParser(description="Serve the where inventory over MCP stdio.")
    parser.add_argument(
        "--allow-local-only",
        action="store_true",
        help="Use the unsynced inventory for local tests.",
    )
    args = parser.parse_args()
    asyncio.run(run_stdio(allow_local_only=args.allow_local_only))
