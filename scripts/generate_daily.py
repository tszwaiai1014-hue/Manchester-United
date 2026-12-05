#!/usr/bin/env python3
"""
紅魔日報 (Red Devils Daily) — Python 自動化生成腳本
支援三種模式（完全不依賴 Google AI Studio）：
  1. OpenAI 相容 API（OpenRouter / Groq / DeepSeek / GitHub Models / 本機 Ollama）
  2. 免 API Key 自動繁中翻譯模式（預設：香港繁中新聞源 + 免費自動翻譯英文報導）
  3. 官方 google-genai SDK（選用）
"""

from __future__ import annotations

import argparse
import datetime as dt
import html
import json
import os
import re
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, List, Literal, Optional

ROOT_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT_DIR / "data"
ARCHIVE_DIR = ROOT_DIR / "archive"
TEMPLATE_PATH = ROOT_DIR / "templates" / "daily_template.html"
LEGENDS_PATH = DATA_DIR / "legends.json"
ARCHIVE_INDEX_PATH = DATA_DIR / "archive_index.json"

USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"


def load_dotenv(env_path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not env_path.exists():
        return values
    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        values[k.strip()] = v.strip().strip('"').strip("'")
    return values


def http_get_text(url: str, timeout: int = 12) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8", errors="replace")


def strip_html(text: str) -> str:
    decoded = html.unescape(text or "")
    cleaned = re.sub(r"<[^>]+>", " ", decoded)
    return re.sub(r"\s+", " ", cleaned).strip()


def translate_to_zh_hant(text: str) -> str:
    if not text or re.search(r"[\u4e00-\u9fff]", text):
        return text
    try:
        q = urllib.parse.quote(text)
        url = f"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-TW&dt=t&q={q}"
        data = json.loads(http_get_text(url, timeout=8))
        translated = "".join(seg[0] for seg in data[0] if seg and seg[0]).strip()
        return translated or text
    except Exception:
        return text


def fetch_og_image(url: str) -> str:
    if not url or "news.google.com" in url:
        return ""
    try:
        page = http_get_text(url, timeout=7)
        for pattern in (
            r'<meta[^>]+property=["\']og:image["\'][^>]+content=["\']([^"\']+)["\']',
            r'<meta[^>]+content=["\']([^"\']+)["\'][^>]+property=["\']og:image["\']',
        ):
            m = re.search(pattern, page, re.IGNORECASE)
            if m:
                return m.group(1)
    except Exception:
        pass
    return ""


def fetch_rss(feed_url: str, default_source: str, category: str, max_items: int, edition_date: str) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    try:
        raw_xml = http_get_text(feed_url, timeout=12)
        root = ET.fromstring(raw_xml)
        for item in root.findall(".//item")[:max_items]:
            title = strip_html(item.findtext("title") or "")
            link = (item.findtext("link") or "").strip()
            desc = strip_html(item.findtext("description") or "")
            source_el = item.find("source")
            source = source_el.text.strip() if (source_el is not None and source_el.text) else default_source

            img = ""
            for child in item:
                tag_name = child.tag.split("}")[-1]
                if tag_name in ("thumbnail", "content", "enclosure") and child.attrib.get("url"):
                    u = child.attrib["url"]
                    if u.startswith("http"):
                        img = u
                        break
            if not img and link:
                img = fetch_og_image(link)

            if title and link:
                items.append({
                    "title_en": title,
                    "summary_en": (desc[:240] + "...") if len(desc) > 240 else desc,
                    "source": source,
                    "category": category,
                    "published": edition_date,
                    "url": link,
                    "image": img,
                })
    except Exception as exc:
        print(f"[警告] 無法抓取來源 {default_source}: {exc}")
    return items


def fetch_espn_data(edition_date: str) -> dict[str, Any]:
    standings: list[dict[str, Any]] = []
    upcoming: list[dict[str, Any]] = []
    recent_form: list[dict[str, str]] = []
    last_result = {"date": edition_date, "summary": "請點右側 LiveScore 查看最新戰果"}
    featured_match = {
        "competition": "英超聯賽",
        "date": edition_date,
        "venue": "Old Trafford",
        "home": "曼聯",
        "away": "待更新",
        "score": "VS",
        "status": "賽事追蹤",
        "note": "",
    }

    try:
        st_data = json.loads(http_get_text("https://site.api.espn.com/apis/v2/sports/soccer/eng.1/standings"))
        entries = st_data["children"][0]["standings"]["entries"]
        rows = []
        for entry in entries:
            stat_map = {s["name"]: s.get("displayValue", "") for s in entry.get("stats", [])}
            team = entry["team"]
            is_utd = str(team.get("id")) == "360" or "Man United" in team.get("shortDisplayName", "")
            rows.append({
                "pos": int(stat_map.get("rank", 99)),
                "team": "曼聯 Man Utd" if is_utd else team.get("shortDisplayName", ""),
                "played": stat_map.get("gamesPlayed", "-"),
                "gd": stat_map.get("pointDifferential", "0"),
                "pts": stat_map.get("points", "0"),
                "is_utd": is_utd,
            })
        rows.sort(key=lambda r: r["pos"])
        utd_pos = next((r["pos"] for r in rows if r["is_utd"]), 10)
        selected = [r for r in rows if r["pos"] <= 6 or r["pos"] >= 16 or abs(r["pos"] - utd_pos) <= 2]
        prev = 0
        for r in selected:
            if prev and r["pos"] - prev > 1:
                standings.append({"divider": True})
            standings.append(r)
            prev = r["pos"]
    except Exception as exc:
        print(f"[警告] ESPN 積分榜抓取失敗: {exc}")

    try:
        hk_tz = dt.timezone(dt.timedelta(hours=8))
        completed, future = [], []
        seen_ids: set[str] = set()

        def parse_events(events_list: list[dict[str, Any]]) -> None:
            for ev in events_list:
                ev_id = str(ev.get("id", ""))
                if ev_id and ev_id in seen_ids:
                    continue
                if ev_id:
                    seen_ids.add(ev_id)
                comp = ev["competitions"][0]
                state = comp["status"]["type"]["state"]
                competitors = comp["competitors"]
                home_t = next(c for c in competitors if c["homeAway"] == "home")
                away_t = next(c for c in competitors if c["homeAway"] == "away")
                ev_dt = dt.datetime.fromisoformat(ev["date"].replace("Z", "+00:00")).astimezone(hk_tz)
                is_home_utd = str(home_t["team"]["id"]) == "360"
                opp = away_t["team"]["shortDisplayName"] if is_home_utd else home_t["team"]["shortDisplayName"]
                if state == "post":
                    hs = int(float(home_t.get("score", {}).get("value", 0)))
                    as_ = int(float(away_t.get("score", {}).get("value", 0)))
                    res = "D" if hs == as_ else ("W" if (is_home_utd and hs > as_) or (not is_home_utd and as_ > hs) else "L")
                    completed.append({
                        "dt": ev_dt,
                        "date": ev_dt.strftime("%Y-%m-%d"),
                        "result": res,
                        "summary": f"{home_t['team']['shortDisplayName']} {hs}–{as_} {away_t['team']['shortDisplayName']}",
                    })
                else:
                    score_txt = "VS"
                    status_txt = "下一場焦點戰"
                    if state == "in":
                        hs = int(float(home_t.get("score", {}).get("value", 0)))
                        as_ = int(float(away_t.get("score", {}).get("value", 0)))
                        score_txt = f"{hs} – {as_}"
                        status_txt = comp["status"]["type"].get("shortDetail") or "進行中"
                    future.append({
                        "dt": ev_dt,
                        "date": ev_dt.strftime("%m/%d %H:%M"),
                        "date_full": ev_dt.strftime("%Y-%m-%d %H:%M HKT"),
                        "opponent": opp,
                        "home": "曼聯 Man Utd" if is_home_utd else home_t["team"]["shortDisplayName"],
                        "away": "曼聯 Man Utd" if not is_home_utd else away_t["team"]["shortDisplayName"],
                        "score": score_txt,
                        "status": status_txt,
                        "venue_code": "H" if is_home_utd else "A",
                        "venue": comp.get("venue", {}).get("fullName", "Old Trafford"),
                        "competition": "英超聯賽",
                    })

        # 1) Completed results
        try:
            sch_past = json.loads(http_get_text("https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/teams/360/schedule"))
            parse_events(sch_past.get("events", []))
        except Exception as exc:
            print(f"[警告] ESPN 已完賽賽程抓取失敗: {exc}")

        # 2) Upcoming fixtures (?fixture=true)
        for fixture_url in (
            "https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/teams/360/schedule?fixture=true",
            "https://site.web.api.espn.com/apis/site/v2/sports/soccer/all/teams/360/schedule?fixture=true",
        ):
            try:
                sch_fut = json.loads(http_get_text(fixture_url))
                parse_events(sch_fut.get("events", []))
                if future:
                    break
            except Exception as exc:
                print(f"[警告] ESPN 未來賽程抓取失敗 ({fixture_url}): {exc}")

        # 3) Fallback nextEvent from team overview endpoint
        if not future:
            try:
                team_info = json.loads(http_get_text("https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/teams/360"))
                parse_events(team_info.get("team", {}).get("nextEvent", []))
            except Exception as exc:
                print(f"[警告] ESPN 球隊下一場資訊抓取失敗: {exc}")

        completed.sort(key=lambda x: x["dt"])
        if completed:
            last = completed[-1]
            last_result = {"date": last["date"], "summary": last["summary"]}
            recent_form = [{"result": m["result"], "detail": f"{m['date']}: {m['summary']}"} for m in completed[-5:]]
        future.sort(key=lambda x: x["dt"])
        if future:
            nxt = future[0]
            featured_match = {
                "competition": nxt["competition"],
                "date": nxt["date_full"],
                "venue": nxt["venue"],
                "home": nxt["home"],
                "away": nxt["away"],
                "score": nxt["score"],
                "status": nxt["status"],
                "note": "",
            }
            upcoming = [
                {"opponent": f["opponent"], "venue_code": f["venue_code"], "date": f["date"], "competition": "英超"}
                for f in future[:5]
            ]
    except Exception as exc:
        print(f"[警告] ESPN 賽程抓取失敗: {exc}")

    return {
        "standings": standings,
        "upcoming": upcoming,
        "recent_form": recent_form,
        "last_result": last_result,
        "featured_match": featured_match,
    }


def build_prompt(edition_date: str, raw_news: list[dict[str, Any]], raw_pundits: list[dict[str, Any]]) -> str:
    return f"""你是「紅魔日報 Red Devils Daily」總編輯，請以地道香港繁體中文為曼聯球迷編譯今日（{edition_date}）日報。
以下是抓到的原始新聞：
{json.dumps(raw_news[:16], ensure_ascii=False)}

以下是評論員分析原文：
{json.dumps(raw_pundits[:8], ensure_ascii=False)}

請嚴格只回傳純 JSON（勿加 Markdown 圍欄），包含欄位：
- editor_brief (70-110字繁體中文導語)
- hero (物件：badge, source, published, title_zh, summary_zh, title_en, url, image)
- news (6-8則陣列，每則含 category[headline|transfer|x], source, published, title_zh, summary_zh, title_en, url, image)
- pundits (3則陣列，每則含 pundit, initials, outlet, published, tag, quote_zh, analysis_zh, title_en, url)
切勿憑空捏造比分或轉會結果，必須保留原始 url 與 image。"""


def parse_json_payload(raw_text: str) -> dict[str, Any]:
    text = raw_text.strip()
    m = re.search(r"```(?:json)?\s*(\{.*\})\s*```", text, re.DOTALL)
    if m:
        text = m.group(1)
    elif "{" in text and "}" in text:
        text = text[text.find("{") : text.rfind("}") + 1]
    return json.loads(text)


def curate_with_openai_compat(
    base_url: str,
    api_key: str,
    model: str,
    edition_date: str,
    raw_news: list[dict[str, Any]],
    raw_pundits: list[dict[str, Any]],
) -> dict[str, Any]:
    endpoint = base_url.rstrip("/") + "/chat/completions"
    payload = json.dumps({
        "model": model,
        "temperature": 0.3,
        "messages": [
            {"role": "system", "content": "你是專業香港繁體中文足球總編輯，只輸出合法 JSON。"},
            {"role": "user", "content": build_prompt(edition_date, raw_news, raw_pundits)},
        ],
    }).encode("utf-8")
    req = urllib.request.Request(
        endpoint,
        data=payload,
        method="POST",
        headers={
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json; charset=utf-8",
            "HTTP-Referer": "https://localhost/red-devils-daily",
            "X-Title": "Red Devils Daily",
        },
    )
    with urllib.request.urlopen(req, timeout=90) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    return parse_json_payload(data["choices"][0]["message"]["content"])


def curate_with_gemini(
    api_key: str,
    model: str,
    edition_date: str,
    raw_news: list[dict[str, Any]],
    raw_pundits: list[dict[str, Any]],
    enable_search: bool,
) -> dict[str, Any]:
    from google import genai
    from pydantic import BaseModel, Field

    class HeroItem(BaseModel):
        badge: str = Field(default="今日重磅頭條")
        source: str
        published: str = Field(default=edition_date)
        title_zh: str
        summary_zh: str
        title_en: str = Field(default="")
        url: str
        image: str = Field(default="")

    class NewsItem(BaseModel):
        category: Literal["headline", "transfer", "x"]
        source: str
        published: str = Field(default=edition_date)
        title_zh: str
        summary_zh: str
        title_en: str = Field(default="")
        url: str
        image: str = Field(default="")

    class PunditItem(BaseModel):
        pundit: str
        initials: str = Field(default="MU")
        outlet: str
        published: str = Field(default=edition_date)
        tag: str = Field(default="名宿評論")
        quote_zh: str
        analysis_zh: str
        title_en: str = Field(default="")
        url: str

    class CuratedEdition(BaseModel):
        editor_brief: str
        hero: HeroItem
        news: List[NewsItem]
        pundits: List[PunditItem]

    client = genai.Client(api_key=api_key)
    kwargs: dict[str, Any] = {
        "model": model,
        "input": build_prompt(edition_date, raw_news, raw_pundits),
        "response_format": {
            "type": "text",
            "mime_type": "application/json",
            "schema": CuratedEdition.model_json_schema(),
        },
    }
    if enable_search:
        kwargs["tools"] = [{"type": "google_search"}]

    interaction = client.interactions.create(**kwargs)
    return CuratedEdition.model_validate_json(interaction.output_text).model_dump()


def fetch_legend_image(legend: dict[str, Any]) -> str:
    wiki_title = legend.get("wiki_title") or re.sub(r"^Sir\s+", "", legend.get("name_en", ""), flags=re.I).strip().replace(" ", "_")
    if not wiki_title:
        return legend.get("image") or "assets/cover-legend.jpg"
    try:
        q = urllib.parse.quote(wiki_title)
        api_url = f"https://en.wikipedia.org/w/api.php?action=query&titles={q}&prop=pageimages&pithumbsize=900&format=json&redirects=1"
        data = json.loads(http_get_text(api_url, timeout=10))
        pages = data.get("query", {}).get("pages", {})
        for page in pages.values():
            thumb = page.get("thumbnail", {}).get("source")
            if thumb and thumb.startswith("http"):
                return thumb
    except Exception as exc:
        print(f"[警告] 無法抓取名宿 {wiki_title} 圖片: {exc}")
    return legend.get("image") or "assets/cover-legend.jpg"


def select_legend(edition_date: str, archives: list[dict[str, Any]]) -> dict[str, Any]:
    legends = json.loads(LEGENDS_PATH.read_text(encoding="utf-8"))
    used = {a.get("legend_id") for a in archives if a.get("date") != edition_date and a.get("legend_id")}
    pool = [lg for lg in legends if lg["id"] not in used] or legends
    chosen = dict(pool[sum(ord(ch) for ch in edition_date) % len(pool)])
    chosen["image"] = fetch_legend_image(chosen)
    return chosen


def update_archive_index(edition_date: str, headline: str, legend_id: str) -> list[dict[str, Any]]:
    archives: list[dict[str, Any]] = []
    if ARCHIVE_INDEX_PATH.exists():
        archives = json.loads(ARCHIVE_INDEX_PATH.read_text(encoding="utf-8"))
    archives = [a for a in archives if a.get("date") != edition_date]
    archives.append({
        "date": edition_date,
        "headline": headline,
        "legend_id": legend_id,
        "file": f"archive/{edition_date}.html",
    })
    archives.sort(key=lambda x: x["date"], reverse=True)
    ARCHIVE_INDEX_PATH.write_text(json.dumps(archives, ensure_ascii=False, indent=2), encoding="utf-8")
    return archives


def render_all_html(archives: list[dict[str, Any]]) -> None:
    tpl = TEMPLATE_PATH.read_text(encoding="utf-8")
    ARCHIVE_DIR.mkdir(parents=True, exist_ok=True)
    archive_json = json.dumps(archives, ensure_ascii=False).replace("</script", r"<\/script")

    for idx, entry in enumerate(archives):
        date_str = entry["date"]
        data_file = DATA_DIR / f"{date_str}.json"
        if not data_file.exists():
            continue
        edition_obj = json.loads(data_file.read_text(encoding="utf-8"))
        edition_json = json.dumps(edition_obj, ensure_ascii=False).replace("</script", r"<\/script")
        title = f"紅魔日報 Red Devils Daily — {date_str} 曼聯每日新聞與名宿精選"

        arch_html = (
            tpl.replace("__PAGE_TITLE__", title)
            .replace("__EDITION_DATE__", date_str)
            .replace("__BASE_PATH__", "../")
            .replace("__EDITION_JSON__", edition_json)
            .replace("__ARCHIVE_INDEX_JSON__", archive_json)
        )
        (ARCHIVE_DIR / f"{date_str}.html").write_text(arch_html, encoding="utf-8")

        if idx == 0:
            root_html = (
                tpl.replace("__PAGE_TITLE__", title)
                .replace("__EDITION_DATE__", date_str)
                .replace("__BASE_PATH__", "")
                .replace("__EDITION_JSON__", edition_json)
                .replace("__ARCHIVE_INDEX_JSON__", archive_json)
            )
            (ROOT_DIR / "index.html").write_text(root_html, encoding="utf-8")


def get_hk_now() -> dt.datetime:
    return dt.datetime.now(dt.timezone(dt.timedelta(hours=8)))


def main() -> None:
    parser = argparse.ArgumentParser(description="紅魔日報每日生成工具")
    parser.add_argument("--date", default="", help="出刊日期 (YYYY-MM-DD)，留空預設香港今日日期")
    parser.add_argument("--render-only", action="store_true", help="僅從既有 data/YYYY-MM-DD.json 重新渲染 HTML")
    args = parser.parse_args()

    hk_now = get_hk_now()
    edition_date = args.date.strip() or hk_now.date().isoformat()
    if args.render_only:
        edition = json.loads((DATA_DIR / f"{edition_date}.json").read_text(encoding="utf-8"))
        archives = update_archive_index(edition_date, edition["hero"]["title_zh"], edition["legend"]["id"])
        render_all_html(archives)
        print(f"[完成] 已重新渲染 index.html 與 archive/{edition_date}.html")
        return

    env = load_dotenv(ROOT_DIR / ".env")
    ai_base = os.environ.get("AI_BASE_URL") or env.get("AI_BASE_URL", "")
    ai_key = os.environ.get("AI_API_KEY") or env.get("AI_API_KEY", "")
    ai_model = os.environ.get("AI_MODEL") or env.get("AI_MODEL", "")
    gemini_key = os.environ.get("GEMINI_API_KEY") or env.get("GEMINI_API_KEY", "")
    gemini_model = os.environ.get("GEMINI_MODEL") or env.get("GEMINI_MODEL", "gemini-4-hydrogen")
    enable_search = env.get("ENABLE_GEMINI_SEARCH", "true").lower() != "false"
    enable_free_translate = env.get("ENABLE_FREE_TRANSLATE", "true").lower() != "false"

    raw_news = []
    raw_news += fetch_rss("https://news.google.com/rss/search?q=%E6%9B%BC%E8%81%AF+when:3d&hl=zh-HK&gl=HK&ceid=HK:zh-Hant", "香港體育媒體", "headline", 4, edition_date)
    raw_news += fetch_rss("https://feeds.bbci.co.uk/sport/football/teams/manchester-united/rss.xml", "BBC Sport", "headline", 4, edition_date)
    raw_news += fetch_rss("https://www.theguardian.com/football/manchester-united/rss", "The Guardian", "headline", 4, edition_date)
    raw_news += fetch_rss("https://news.google.com/rss/search?q=site:goal.com+%22Manchester+United%22+when:4d&hl=en-GB&gl=GB&ceid=GB:en", "Goal.com", "transfer", 4, edition_date)
    raw_news += fetch_rss("https://news.google.com/rss/search?q=(site:livescore.com+OR+site:skysports.com)+%22Manchester+United%22+when:4d&hl=en-GB&gl=GB&ceid=GB:en", "Sky / LiveScore", "headline", 3, edition_date)
    raw_news += fetch_rss("https://news.google.com/rss/search?q=%22Manchester+United%22+(%22Fabrizio+Romano%22+OR+%22David+Ornstein%22+OR+%22Laurie+Whitwell%22+OR+transfer)+when:4d&hl=en-GB&gl=GB&ceid=GB:en", "X 名記動態", "x", 4, edition_date)

    raw_pundits = fetch_rss(
        "https://news.google.com/rss/search?q=%22Manchester+United%22+(%22Gary+Neville%22+OR+%22Roy+Keane%22+OR+%22Paul+Scholes%22+OR+%22The+Athletic%22+OR+tactics)+when:7d&hl=en-GB&gl=GB&ceid=GB:en",
        "球評與戰術分析",
        "pundit",
        5,
        edition_date,
    )

    espn = fetch_espn_data(edition_date)
    existing_archives = json.loads(ARCHIVE_INDEX_PATH.read_text(encoding="utf-8")) if ARCHIVE_INDEX_PATH.exists() else []
    legend = select_legend(edition_date, existing_archives)

    ai_mode = ""
    curated: Optional[dict[str, Any]] = None
    if ai_base and ai_key and ai_model:
        try:
            curated = curate_with_openai_compat(ai_base, ai_key, ai_model, edition_date, raw_news, raw_pundits)
            ai_mode = f"AI 深度編譯 ({ai_model})"
        except Exception as exc:
            print(f"[警告] OpenAI 相容 AI 失敗，切換至免 Key 自動繁中模式：{exc}")
    elif gemini_key:
        try:
            curated = curate_with_gemini(gemini_key, gemini_model, edition_date, raw_news, raw_pundits, enable_search)
            ai_mode = f"Gemini AI 繁中編譯 ({gemini_model})"
        except Exception as exc:
            print(f"[警告] Gemini API 失敗，切換至免 Key 自動繁中模式：{exc}")

    if curated:
        hero = curated["hero"]
        news_items = curated["news"]
        pundit_items = curated["pundits"]
        editor_brief = curated["editor_brief"]
    else:
        tr = translate_to_zh_hant if enable_free_translate else (lambda s: s)
        first = raw_news[0] if raw_news else {
            "title_en": "曼聯每日新聞匯總",
            "summary_en": "最新奧脫福動態整理。",
            "source": "紅魔日報",
            "published": edition_date,
            "url": "https://www.manutd.com",
            "image": "",
        }
        h_title = tr(first["title_en"])
        hero = {
            "badge": "今日頭條",
            "source": first["source"],
            "published": first["published"],
            "title_zh": h_title,
            "summary_zh": tr(first["summary_en"]),
            "title_en": first["title_en"] if first["title_en"] != h_title else "",
            "url": first["url"],
            "image": first["image"] or "assets/hero-old-trafford.jpg",
        }
        news_items = []
        for n in raw_news[1:9]:
            t_zh = tr(n["title_en"])
            news_items.append({
                "category": n["category"],
                "source": n["source"],
                "published": n["published"],
                "title_zh": t_zh,
                "summary_zh": tr(n["summary_en"]),
                "title_en": n["title_en"] if n["title_en"] != t_zh else "",
                "url": n["url"],
                "image": n["image"],
            })
        pundit_items = []
        for p in raw_pundits[:3]:
            q_zh = tr(p["title_en"])
            pundit_items.append({
                "pundit": p["source"],
                "initials": "MU",
                "outlet": p["source"],
                "published": p["published"],
                "tag": "球評焦點",
                "quote_zh": q_zh,
                "analysis_zh": tr(p["summary_en"]),
                "title_en": p["title_en"] if p["title_en"] != q_zh else "",
                "url": p["url"],
            })
        editor_brief = f"今日紅魔焦點：{h_title}。以下為您精選最新曼聯動態、賽程積分、球評觀點及今日昔日名宿專欄。"

    d = dt.date.fromisoformat(edition_date)
    weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    edition = {
        "date": edition_date,
        "date_display": f"{d.year} 年 {d.month} 月 {d.day} 日（星期{weekdays[d.weekday()]}）",
        "generated_at": hk_now.strftime("%Y-%m-%d %H:%M:%S (HKT)"),
        "ai_mode": ai_mode,
        "editor_brief": editor_brief,
        "hero": hero,
        "featured_match": espn["featured_match"],
        "last_result": espn["last_result"],
        "recent_form": espn["recent_form"],
        "news": news_items,
        "pundits": pundit_items,
        "upcoming_fixtures": espn["upcoming"],
        "standings": espn["standings"],
        "standings_note": "英超最新積分",
        "legend": legend,
    }

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    (DATA_DIR / f"{edition_date}.json").write_text(json.dumps(edition, ensure_ascii=False, indent=2), encoding="utf-8")
    archives = update_archive_index(edition_date, hero["title_zh"], legend["id"])
    render_all_html(archives)
    print(f"[完成] 已產生 index.html 與 archive/{edition_date}.html（今日名宿：{legend['name_zh']}）")


if __name__ == "__main__":
    main()
