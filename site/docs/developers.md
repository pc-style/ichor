---
title: These docs for agents
description: Read the Ichor docs from a coding agent through MCP, a JSON API, Markdown copies and llms.txt. No key is needed.
---

Everything on this site can be read by a program. It is public and read-only, so there are no keys, accounts or scopes, and no sandbox is needed.

## Connect over MCP

The server at `https://ichor.pcstyle.dev/mcp` speaks Streamable HTTP. Its tools are `search_docs`, `get_page`, `list_pages` and `get_navigation`.

```sh
claude mcp add --transport http ichor https://ichor.pcstyle.dev/mcp
codex mcp add ichor --url https://ichor.pcstyle.dev/mcp
```

## Read pages as Markdown

Add `.md` to the address of a page, or ask for the page with `Accept: text/markdown`:

```sh
curl https://ichor.pcstyle.dev/guide/set-up.md
curl -H 'Accept: text/markdown' https://ichor.pcstyle.dev/guide/set-up
```

[`/llms.txt`](https://ichor.pcstyle.dev/llms.txt) lists all pages, and [`/llms-full.txt`](https://ichor.pcstyle.dev/llms-full.txt) holds all of their text. [`/skill.md`](https://ichor.pcstyle.dev/skill.md) is a skill that a coding agent can install.

## Use the JSON API

| Address | Answer |
|---|---|
| `/api/docs/pages.json` | All pages, with title and description |
| `/api/docs/pages/guide/set-up.json` | One page, with its Markdown |
| `/api/docs/navigation.json` | The sidebar |
| `/api/docs/search?q=menu` | Full-text search |

[`/openapi.json`](https://ichor.pcstyle.dev/openapi.json) describes it in OpenAPI 3.1. An error is `application/problem+json` with a stable `code`, a `detail` and a `resolution`.

## What may change

The API has no version in its address. New fields can appear at any time. If a field or an address has to go, this page says so at least 90 days before.
