#!/usr/bin/env python3

import argparse
import json
import os
import re
import sys
import textwrap
import uuid
from pathlib import Path


SYSTEM_PROMPT = """你是“牛马 Agent”的日报整理 Agent。

你的任务是把用户当天的本地工作事件整理成日报素材池、日报草稿、站会稿和待跟进事项。

硬性要求：
1. 只基于输入事件总结，不要编造事实、数字、项目名或人名。
2. 输出必须是合法 JSON，不要 Markdown，不要代码块，不要解释。
3. 每个 DigestItem 都必须包含 id、title、detail、sourceEventIDs。
4. sourceEventIDs 只能引用输入事件里的 id；如果无法确定来源，使用空数组。
5. 语气克制，适合互联网打工人的日报：专业、具体、不夸张。
6. “给领导看的版”可以更重视结果、协作和风险控制，但不能虚构影响。
7. 疑似敏感内容只放入 excludedSensitiveItems，不要写入日报正文。

JSON 结构：
{
  "date": "YYYY-MM-DD",
  "materials": {
    "completed": [DigestItem],
    "communications": [DigestItem],
    "investigations": [DigestItem],
    "risks": [DigestItem],
    "tomorrow": [DigestItem]
  },
  "reports": {
    "concise": "string",
    "normal": "string",
    "leadership": "string",
    "technical": "string"
  },
  "standup": {
    "yesterday": ["string"],
    "today": ["string"],
    "blockers": ["string"]
  },
  "followups": [DigestItem],
  "excludedSensitiveItems": [DigestItem],
  "sourceEventIDs": ["event-uuid"]
}
"""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="agent_worker")
    subparsers = parser.add_subparsers(dest="command", required=True)

    generate = subparsers.add_parser("generate")
    generate.add_argument("--date", required=True)
    generate.add_argument("--input", required=True)
    generate.add_argument("--output", required=True)
    generate.add_argument("--template", default="all")
    generate.add_argument("--model", default=os.getenv("LLM_MODEL", "nvidia/nemotron-3-super-120b-a12b:free"))
    generate.add_argument("--provider", default="openrouter")
    generate.add_argument("--base-url", default=os.getenv("LLM_BASE_URL", "https://openrouter.ai/api/v1"))
    generate.add_argument("--sensitive-words", default="[]")
    generate.add_argument("--max-events", type=int, default=180)

    return parser.parse_args()


def main() -> int:
    args = parse_args()
    if args.command == "generate":
        return generate(args)
    return 2


def generate(args: argparse.Namespace) -> int:
    input_path = Path(args.input)
    output_path = Path(args.output)
    output_path.parent.mkdir(parents=True, exist_ok=True)

    try:
        sensitive_words = json.loads(args.sensitive_words)
        if not isinstance(sensitive_words, list):
            sensitive_words = []
    except json.JSONDecodeError:
        sensitive_words = []

    events = load_events(input_path, sensitive_words=sensitive_words, max_events=args.max_events)
    payload = {
        "date": args.date,
        "eventCount": len(events),
        "events": events,
    }

    try:
        response_text = run_openhands_completion(
            model=normalize_model(args.provider, args.model),
            api_key=os.getenv("LLM_API_KEY", ""),
            base_url=args.base_url,
            payload=payload,
        )
    except Exception as exc:
        print(str(exc), file=sys.stderr)
        return 3

    raw_path = output_path.with_suffix(".raw.txt")
    raw_path.write_text(response_text, encoding="utf-8")

    try:
        parsed = extract_json(response_text)
        normalized = normalize_digest(parsed, date=args.date, event_ids=[event["id"] for event in events])
    except Exception as exc:
        print(f"模型输出不是可用的 digest JSON，原始输出已保存到 {raw_path}: {exc}", file=sys.stderr)
        return 4

    output_path.write_text(
        json.dumps(normalized, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print(str(output_path))
    return 0


def load_events(path: Path, sensitive_words: list[str], max_events: int) -> list[dict]:
    if not path.exists():
        return []

    events: list[dict] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            continue
        if event.get("excluded") is True:
            continue

        text = str(event.get("text", "")).strip()
        if not text:
            continue

        redacted, touched = redact(text, sensitive_words)
        events.append(
            {
                "id": str(event.get("id", "")),
                "time": str(event.get("timestamp", "")),
                "type": str(event.get("type", "")),
                "source": str(event.get("source", "")),
                "text": truncate(redacted, 500),
                "sensitivity": "redacted" if touched else str(event.get("sensitivity", "normal")),
                "metadata": compact_metadata(event.get("metadata", {})),
            }
        )

    return events[-max_events:]


def compact_metadata(metadata: object) -> dict:
    if not isinstance(metadata, dict):
        return {}

    keep = {}
    for key in ["bundle_id", "window_title", "repo_path", "commit", "shortstat", "locale"]:
        value = metadata.get(key)
        if value:
            keep[key] = truncate(str(value), 220)
    return keep


def redact(text: str, sensitive_words: list[str]) -> tuple[str, bool]:
    result = text
    touched = False
    for raw_word in sensitive_words:
        word = str(raw_word).strip()
        if not word:
            continue
        pattern = re.compile(re.escape(word), re.IGNORECASE)
        result, count = pattern.subn("[已脱敏]", result)
        touched = touched or count > 0
    return result, touched


def truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    return text[: limit - 1] + "…"


def normalize_model(provider: str, model: str) -> str:
    model = model.strip()
    provider = provider.strip()
    if not model:
        return "openai/gpt-4o-mini"
    if provider and model.startswith(f"{provider}/"):
        return model
    if provider and provider != "openai":
        return f"{provider}/{model}"
    if "/" not in model and provider:
        return f"{provider}/{model}"
    return model


def run_openhands_completion(model: str, api_key: str, base_url: str, payload: dict) -> str:
    if not api_key.strip():
        raise RuntimeError("LLM_API_KEY 为空，请先在设置里配置 API Key。")

    try:
        from openhands.sdk import LLM, Message, TextContent
        from pydantic import SecretStr
    except Exception as exc:
        raise RuntimeError(
            "缺少 OpenHands SDK。请先执行：python3 -m pip install -r agent_worker/requirements.txt"
        ) from exc

    llm = LLM(
        model=model,
        api_key=SecretStr(api_key),
        base_url=base_url.strip() or None,
        usage_id="slave_digest",
    )

    user_prompt = textwrap.dedent(
        f"""
        请为下面这一天的工作事件生成 digest JSON。

        输入：
        {json.dumps(payload, ensure_ascii=False)}
        """
    ).strip()

    response = llm.completion(
        messages=[
            Message(role="system", content=[TextContent(text=SYSTEM_PROMPT)]),
            Message(role="user", content=[TextContent(text=user_prompt)]),
        ]
    )

    pieces = []
    for content in response.message.content:
        text = getattr(content, "text", None)
        if text:
            pieces.append(text)

    result = "\n".join(pieces).strip()
    if not result:
        raise RuntimeError("模型没有返回文本。")
    return result


def extract_json(text: str) -> dict:
    stripped = text.strip()
    if stripped.startswith("```"):
        stripped = re.sub(r"^```(?:json)?", "", stripped, flags=re.IGNORECASE).strip()
        stripped = re.sub(r"```$", "", stripped).strip()

    try:
        return json.loads(stripped)
    except json.JSONDecodeError:
        start = stripped.find("{")
        end = stripped.rfind("}")
        if start < 0 or end < start:
            raise
        return json.loads(stripped[start : end + 1])


def normalize_digest(value: dict, date: str, event_ids: list[str]) -> dict:
    allowed_event_ids = set(event_ids)

    def item(raw: object) -> dict:
        if not isinstance(raw, dict):
            raw = {"title": str(raw), "detail": "", "sourceEventIDs": []}

        source_ids = []
        for raw_id in raw.get("sourceEventIDs", []):
            source_id = str(raw_id)
            if source_id in allowed_event_ids:
                source_ids.append(source_id)

        return {
            "id": str(raw.get("id") or uuid.uuid4()),
            "title": str(raw.get("title", "")).strip(),
            "detail": str(raw.get("detail", "")).strip(),
            "sourceEventIDs": source_ids,
        }

    def item_list(raw: object) -> list[dict]:
        if not isinstance(raw, list):
            return []
        return [item(entry) for entry in raw if str(entry).strip()]

    materials = value.get("materials", {})
    if not isinstance(materials, dict):
        materials = {}

    reports = value.get("reports", {})
    if not isinstance(reports, dict):
        reports = {}

    standup = value.get("standup", {})
    if not isinstance(standup, dict):
        standup = {}

    def string_list(raw: object) -> list[str]:
        if not isinstance(raw, list):
            return []
        return [str(entry).strip() for entry in raw if str(entry).strip()]

    source_event_ids = []
    for raw_id in value.get("sourceEventIDs", []):
        source_id = str(raw_id)
        if source_id in allowed_event_ids:
            source_event_ids.append(source_id)

    if not source_event_ids:
        source_event_ids = sorted(allowed_event_ids)

    return {
        "date": str(value.get("date") or date),
        "materials": {
            "completed": item_list(materials.get("completed", [])),
            "communications": item_list(materials.get("communications", [])),
            "investigations": item_list(materials.get("investigations", [])),
            "risks": item_list(materials.get("risks", [])),
            "tomorrow": item_list(materials.get("tomorrow", [])),
        },
        "reports": {
            "concise": str(reports.get("concise", "")).strip(),
            "normal": str(reports.get("normal", "")).strip(),
            "leadership": str(reports.get("leadership", "")).strip(),
            "technical": str(reports.get("technical", "")).strip(),
        },
        "standup": {
            "yesterday": string_list(standup.get("yesterday", [])),
            "today": string_list(standup.get("today", [])),
            "blockers": string_list(standup.get("blockers", [])),
        },
        "followups": item_list(value.get("followups", [])),
        "excludedSensitiveItems": item_list(value.get("excludedSensitiveItems", [])),
        "sourceEventIDs": source_event_ids,
    }


if __name__ == "__main__":
    raise SystemExit(main())
