<#
.SYNOPSIS
  紅魔日報 (Red Devils Daily) — 每日曼聯新聞、賽程積分與名宿專欄自動化生成腳本 (Windows PowerShell 原生免安裝版)

.DESCRIPTION
  完全不依賴 Google AI Studio！支援三種運行模式：
  1) OpenAI 相容 AI 模式（OpenRouter / Groq / DeepSeek / GitHub Models / 本機 Ollama）
  2) 免 API Key 自動繁中翻譯模式（預設：抓取英文媒體 + 香港繁中新聞源，自動免費翻譯為繁體中文）
  3) Gemini API 模式（選用）

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\update_daily.ps1
  powershell -ExecutionPolicy Bypass -File .\scripts\update_daily.ps1 -RenderOnly -Date 2026-12-05
#>

param(
    [switch]$RenderOnly,
    [string]$Date = (Get-Date -Format "yyyy-MM-dd"),
    [switch]$OpenBrowser
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$RootDir          = Split-Path -Parent $PSScriptRoot
$DataDir          = Join-Path $RootDir "data"
$ArchiveDir       = Join-Path $RootDir "archive"
$TemplateDir      = Join-Path $RootDir "templates"
$TemplatePath     = Join-Path $TemplateDir "daily_template.html"
$LegendsPath      = Join-Path $DataDir "legends.json"
$ArchiveIndexPath = Join-Path $DataDir "archive_index.json"
$Utf8NoBom        = New-Object System.Text.UTF8Encoding($false)

function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-Utf8([string]$Path, [string]$Content) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Content, $Utf8NoBom)
}

function Load-DotEnv([string]$EnvPath) {
    $vars = @{}
    if (Test-Path $EnvPath) {
        foreach ($line in (Read-Utf8 $EnvPath) -split "`r?`n") {
            $trimmed = $line.Trim()
            if (-not $trimmed -or $trimmed.StartsWith("#")) { continue }
            $idx = $trimmed.IndexOf("=")
            if ($idx -gt 0) {
                $k = $trimmed.Substring(0, $idx).Trim()
                $v = $trimmed.Substring($idx + 1).Trim().Trim('"').Trim("'")
                $vars[$k] = $v
            }
        }
    }
    return $vars
}

function Strip-Html([string]$Html) {
    if (-not $Html) { return "" }
    $decoded = [System.Net.WebUtility]::HtmlDecode($Html)
    $clean = [Regex]::Replace($decoded, "<[^>]+>", " ")
    $clean = [Regex]::Replace($clean, "\s+", " ").Trim()
    return $clean
}

function Escape-ScriptJson([string]$JsonText) {
    return $JsonText -replace "</script", "<\/script"
}

function Translate-ToZhHant([string]$Text) {
    if (-not $Text -or $Text -match "[\u4e00-\u9fff]") { return $Text }
    try {
        $q = [System.Uri]::EscapeDataString($Text)
        $uri = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-TW&dt=t&q=$q"
        $resp = Invoke-RestMethod -Uri $uri -TimeoutSec 8 -Headers @{ "User-Agent" = "Mozilla/5.0" }
        $sb = New-Object System.Text.StringBuilder
        foreach ($seg in $resp[0]) {
            if ($seg[0]) { [void]$sb.Append($seg[0]) }
        }
        $translated = $sb.ToString().Trim()
        if ($translated) { return $translated }
    } catch {}
    return $Text
}

function Render-HtmlFromData([string]$EditionDate, $EditionObj, $ArchiveList) {
    $tpl = Read-Utf8 $TemplatePath
    $editionJson = Escape-ScriptJson ($EditionObj | ConvertTo-Json -Depth 12 -Compress)
    $archiveJson = Escape-ScriptJson (ConvertTo-Json -InputObject @($ArchiveList) -Depth 6 -Compress)
    $pageTitle = "紅魔日報 Red Devils Daily — $EditionDate 曼聯每日新聞與名宿精選"

    # Archive HTML (archive/YYYY-MM-DD.html)
    $archiveHtml = $tpl.Replace("__PAGE_TITLE__", $pageTitle)
    $archiveHtml = $archiveHtml.Replace("__EDITION_DATE__", $EditionDate)
    $archiveHtml = $archiveHtml.Replace("__BASE_PATH__", "../")
    $archiveHtml = $archiveHtml.Replace("__EDITION_JSON__", $editionJson)
    $archiveHtml = $archiveHtml.Replace("__ARCHIVE_INDEX_JSON__", $archiveJson)
    $archiveFile = Join-Path $ArchiveDir "$EditionDate.html"
    Write-Utf8 $archiveFile $archiveHtml

    # If this is the latest edition, also render root index.html
    $sorted = @($ArchiveList | Sort-Object -Property date -Descending)
    if ($sorted.Count -gt 0 -and $sorted[0].date -eq $EditionDate) {
        $indexHtml = $tpl.Replace("__PAGE_TITLE__", $pageTitle)
        $indexHtml = $indexHtml.Replace("__EDITION_DATE__", $EditionDate)
        $indexHtml = $indexHtml.Replace("__BASE_PATH__", "")
        $indexHtml = $indexHtml.Replace("__EDITION_JSON__", $editionJson)
        $indexHtml = $indexHtml.Replace("__ARCHIVE_INDEX_JSON__", $archiveJson)
        Write-Utf8 (Join-Path $RootDir "index.html") $indexHtml
    }
}

function Rebuild-AllArchiveHtml($ArchiveList) {
    foreach ($entry in $ArchiveList) {
        $jsonFile = Join-Path $DataDir "$($entry.date).json"
        if (Test-Path $jsonFile) {
            $obj = (Read-Utf8 $jsonFile) | ConvertFrom-Json
            Render-HtmlFromData -EditionDate $entry.date -EditionObj $obj -ArchiveList $ArchiveList
        }
    }
}

function Update-ArchiveIndex([string]$EditionDate, [string]$Headline, [string]$LegendId) {
    $list = @()
    if (Test-Path $ArchiveIndexPath) {
        $parsed = (Read-Utf8 $ArchiveIndexPath) | ConvertFrom-Json
        if ($parsed -is [System.Array]) { $list = @($parsed) }
        elseif ($parsed) { $list = @($parsed) }
    }
    $filtered = @($list | Where-Object { $_.date -ne $EditionDate })
    $newItem = [PSCustomObject]@{
        date      = $EditionDate
        headline  = $Headline
        legend_id = $LegendId
        file      = "archive/$EditionDate.html"
    }
    $updated = @($filtered + $newItem | Sort-Object -Property date -Descending)
    Write-Utf8 $ArchiveIndexPath (ConvertTo-Json -InputObject @($updated) -Depth 6)
    return $updated
}

function Fetch-OgImage([string]$Url) {
    if (-not $Url -or $Url -like "*news.google.com*") { return "" }
    try {
        $resp = Invoke-WebRequest -Uri $Url -TimeoutSec 7 -UseBasicParsing -Headers @{
            "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"
        }
        $html = $resp.Content
        if ($html -match '<meta[^>]+property=["'']og:image["''][^>]+content=["'']([^"'']+)["'']') {
            return $Matches[1]
        }
        if ($html -match '<meta[^>]+content=["'']([^"'']+)["''][^>]+property=["'']og:image["'']') {
            return $Matches[1]
        }
    } catch {}
    return ""
}

function Fetch-RssItems([string]$FeedUrl, [string]$DefaultSource, [string]$Category, [int]$MaxItems = 6) {
    $results = @()
    try {
        $resp = Invoke-WebRequest -Uri $FeedUrl -TimeoutSec 12 -UseBasicParsing -Headers @{
            "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"
        }
        [xml]$xml = $resp.Content
        $nodes = $xml.SelectNodes("//item")
        $count = 0
        foreach ($node in $nodes) {
            if ($count -ge $MaxItems) { break }
            $title = Strip-Html ($node.SelectSingleNode("title").InnerText)
            $link  = ($node.SelectSingleNode("link").InnerText)
            $desc  = Strip-Html ($node.SelectSingleNode("description").InnerText)
            $pub   = ($node.SelectSingleNode("pubDate").InnerText)
            $srcNode = $node.SelectSingleNode("source")
            $sourceName = if ($srcNode -and $srcNode.InnerText) { $srcNode.InnerText.Trim() } else { $DefaultSource }

            $img = ""
            foreach ($child in $node.ChildNodes) {
                if ($child.LocalName -in @("thumbnail", "content", "enclosure") -and $child.Attributes["url"]) {
                    $u = $child.Attributes["url"].Value
                    if ($u -match "^https?://") { $img = $u; break }
                }
            }
            if (-not $img -and $link) {
                $img = Fetch-OgImage $link
            }

            if ($title -and $link) {
                $shortPub = $Date
                try { $shortPub = ([DateTime]::Parse($pub)).ToString("MM/dd HH:mm") } catch {}
                $results += [PSCustomObject]@{
                    title_en   = $title
                    summary_en = if ($desc.Length -gt 240) { $desc.Substring(0, 240) + "..." } else { $desc }
                    source     = $sourceName
                    category   = $Category
                    published  = $shortPub
                    url        = $link
                    image      = $img
                }
                $count++
            }
        }
    } catch {
        Write-Warning "無法抓取來源 [$DefaultSource]：$($_.Exception.Message)"
    }
    return $results
}

function Fetch-EspnStandingsAndFixtures() {
    $standings = @()
    $upcoming = @()
    $recentForm = @()
    $lastResult = [PSCustomObject]@{ date = $Date; summary = "請點右側連結查看 LiveScore 即時比分" }
    $featuredMatch = [PSCustomObject]@{
        competition = "英超聯賽"
        date        = $Date
        venue       = "Old Trafford"
        home        = "曼聯"
        away        = "待更新"
        score       = "VS"
        status      = "賽事追蹤"
        note        = ""
    }

    try {
        $st = Invoke-RestMethod -Uri "https://site.api.espn.com/apis/v2/sports/soccer/eng.1/standings" -TimeoutSec 12
        $entries = $st.children[0].standings.entries
        $rows = @()
        foreach ($e in $entries) {
            $stats = @{}
            foreach ($s in $e.stats) { $stats[$s.name] = $s.displayValue }
            $pos = [int]$stats["rank"]
            $teamName = $e.team.shortDisplayName
            $isUtd = ($e.team.id -eq "360" -or $teamName -match "Man United|Manchester United")
            $rows += [PSCustomObject]@{
                pos    = $pos
                team   = if ($isUtd) { "曼聯 Man Utd" } else { $teamName }
                played = $stats["gamesPlayed"]
                gd     = $stats["pointDifferential"]
                pts    = $stats["points"]
                is_utd = $isUtd
            }
        }
        $rows = @($rows | Sort-Object -Property pos)
        $utdPos = ($rows | Where-Object { $_.is_utd } | Select-Object -First 1).pos
        $selected = @()
        foreach ($r in $rows) {
            if ($r.pos -le 6 -or $r.pos -ge 16 -or ([Math]::Abs($r.pos - $utdPos) -le 2)) {
                $selected += $r
            }
        }
        $prevPos = 0
        foreach ($r in $selected) {
            if ($prevPos -gt 0 -and ($r.pos - $prevPos) -gt 1) {
                $standings += [PSCustomObject]@{ divider = $true }
            }
            $standings += $r
            $prevPos = $r.pos
        }
    } catch {
        Write-Warning "ESPN 積分榜抓取失敗：$($_.Exception.Message)"
    }

    try {
        $completed = @()
        $future = @()
        $seenIds = @{}

        $urls = @(
            "https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/teams/360/schedule",
            "https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/teams/360/schedule?fixture=true",
            "https://site.web.api.espn.com/apis/site/v2/sports/soccer/all/teams/360/schedule?fixture=true"
        )
        foreach ($u in $urls) {
            try {
                $sch = Invoke-RestMethod -Uri $u -TimeoutSec 12
                foreach ($ev in @($sch.events)) {
                    $evId = [string]$ev.id
                    if ($evId -and $seenIds.ContainsKey($evId)) { continue }
                    if ($evId) { $seenIds[$evId] = $true }
                    $comp = $ev.competitions[0]
                    $state = $comp.status.type.state
                    $homeTeam = ($comp.competitors | Where-Object { $_.homeAway -eq "home" } | Select-Object -First 1)
                    $awayTeam = ($comp.competitors | Where-Object { $_.homeAway -eq "away" } | Select-Object -First 1)
                    $evDate = ([DateTime]::Parse($ev.date)).ToLocalTime()
                    $isHomeUtd = ($homeTeam.team.id -eq "360")
                    $oppName = if ($isHomeUtd) { $awayTeam.team.shortDisplayName } else { $homeTeam.team.shortDisplayName }

                    if ($state -eq "post") {
                        $hScore = [int]$homeTeam.score.value
                        $aScore = [int]$awayTeam.score.value
                        $utdRes = if ($hScore -eq $aScore) { "D" }
                                  elseif (($isHomeUtd -and $hScore -gt $aScore) -or (-not $isHomeUtd -and $aScore -gt $hScore)) { "W" }
                                  else { "L" }
                        $completed += [PSCustomObject]@{
                            date_obj = $evDate
                            date_str = $evDate.ToString("yyyy-MM-dd")
                            result   = $utdRes
                            summary  = "$($homeTeam.team.shortDisplayName) $hScore–$aScore $($awayTeam.team.shortDisplayName)"
                        }
                    } else {
                        $scoreTxt = "VS"
                        $statusTxt = "下一場焦點戰"
                        if ($state -eq "in") {
                            $scoreTxt = "$([int]$homeTeam.score.value) – $([int]$awayTeam.score.value)"
                            $statusTxt = if ($comp.status.type.shortDetail) { $comp.status.type.shortDetail } else { "進行中" }
                        }
                        $future += [PSCustomObject]@{
                            date_obj    = $evDate
                            date        = $evDate.ToString("MM/dd HH:mm")
                            date_full   = $evDate.ToString("yyyy-MM-dd HH:mm HKT")
                            opponent    = $oppName
                            home        = if ($isHomeUtd) { "曼聯 Man Utd" } else { $homeTeam.team.shortDisplayName }
                            away        = if (-not $isHomeUtd) { "曼聯 Man Utd" } else { $awayTeam.team.shortDisplayName }
                            score       = $scoreTxt
                            status      = $statusTxt
                            venue_code  = if ($isHomeUtd) { "H" } else { "A" }
                            venue       = $comp.venue.fullName
                            competition = "英超聯賽"
                        }
                    }
                }
            } catch {}
        }
        $completed = @($completed | Sort-Object -Property date_obj)
        if ($completed.Count -gt 0) {
            $last = $completed[-1]
            $lastResult = [PSCustomObject]@{ date = $last.date_str; summary = $last.summary }
            $last5 = $completed | Select-Object -Last 5
            foreach ($m in $last5) {
                $recentForm += [PSCustomObject]@{
                    result = $m.result
                    detail = "$($m.date_str): $($m.summary)"
                }
            }
        }
        $future = @($future | Sort-Object -Property date_obj)
        if ($future.Count -gt 0) {
            $next = $future[0]
            $featuredMatch = [PSCustomObject]@{
                competition = $next.competition
                date        = $next.date_full
                venue       = $next.venue
                home        = $next.home
                away        = $next.away
                score       = $next.score
                status      = $next.status
                note        = ""
            }
            $upcoming = @($future | Select-Object -First 5 | ForEach-Object {
                [PSCustomObject]@{
                    opponent    = $_.opponent
                    venue_code  = $_.venue_code
                    date        = $_.date
                    competition = "英超"
                }
            })
        }
    } catch {
        Write-Warning "ESPN 賽程抓取失敗：$($_.Exception.Message)"
    }

    return [PSCustomObject]@{
        standings      = $standings
        upcoming       = $upcoming
        recent_form    = $recentForm
        last_result    = $lastResult
        featured_match = $featuredMatch
    }
}

function Fetch-LegendImage($LegendObj) {
    $wikiTitle = if ($LegendObj.wiki_title) { [string]$LegendObj.wiki_title } else { ([string]$LegendObj.name_en -replace "^Sir\s+", "").Trim() -replace "\s+", "_" }
    if ($wikiTitle) {
        try {
            $q = [System.Uri]::EscapeDataString($wikiTitle)
            $apiUrl = "https://en.wikipedia.org/w/api.php?action=query&titles=$q&prop=pageimages&pithumbsize=900&format=json&redirects=1"
            $resp = Invoke-RestMethod -Uri $apiUrl -TimeoutSec 10 -Headers @{ "User-Agent" = "RedDevilsDaily/1.0 (https://github.com/)" }
            foreach ($prop in $resp.query.pages.PSObject.Properties) {
                $thumb = $prop.Value.thumbnail.source
                if ($thumb -and $thumb -match "^https?://") { return $thumb }
            }
        } catch {}
    }
    if ($LegendObj.image) { return $LegendObj.image }
    return "assets/cover-legend.jpg"
}

function Select-LegendOfDay([string]$EditionDate, $ArchiveList) {
    $legends = (Read-Utf8 $LegendsPath) | ConvertFrom-Json
    $usedIds = @($ArchiveList | Where-Object { $_.date -ne $EditionDate -and $_.legend_id } | ForEach-Object { $_.legend_id })
    $available = @($legends | Where-Object { $_.id -notin $usedIds })
    if ($available.Count -eq 0) { $available = @($legends) }
    $seed = [Math]::Abs($EditionDate.GetHashCode())
    $chosen = $available[$seed % $available.Count]
    $imgUrl = Fetch-LegendImage $chosen
    if ($chosen.PSObject.Properties["image"]) { $chosen.image = $imgUrl }
    else { $chosen | Add-Member -NotePropertyName "image" -NotePropertyValue $imgUrl }
    return $chosen
}

function Build-CuratorPrompt([string]$EditionDate, $RawNews, $RawPundits) {
    $newsPayload = ($RawNews | Select-Object -First 16 | ConvertTo-Json -Depth 5 -Compress)
    $punditPayload = ($RawPundits | Select-Object -First 8 | ConvertTo-Json -Depth 5 -Compress)
    return @"
你是「紅魔日報 Red Devils Daily」總編輯，專為香港及台灣曼聯球迷製作每日繁體中文體育日報。
今日日期：$EditionDate

以下是今天抓取到的最新曼聯原始新聞清單：
$newsPayload

以下是抓到的評論員與戰術分析原始文章：
$punditPayload

請嚴格只回傳純 JSON（不要包含 Markdown ```json 標記），結構如下：
{
  "editor_brief": "70-110字繁體中文總編導語",
  "hero": {
    "badge": "今日重磅頭條",
    "source": "來源名稱",
    "published": "發布日期",
    "title_zh": "繁體中文標題",
    "summary_zh": "2-3句繁體中文精煉摘要",
    "title_en": "原文標題",
    "url": "原文連結",
    "image": "圖片URL或空字串"
  },
  "news": [
    {
      "category": "headline 或 transfer 或 x",
      "source": "來源名稱",
      "published": "發布日期",
      "title_zh": "繁體中文標題",
      "summary_zh": "2-3句繁體中文摘要",
      "title_en": "原文標題",
      "url": "原文連結",
      "image": "圖片URL或空字串"
    }
  ],
  "pundits": [
    {
      "pundit": "評論員姓名",
      "initials": "2個英文字母縮寫",
      "outlet": "媒體平台",
      "published": "日期",
      "tag": "簡短主題標籤",
      "quote_zh": "最尖銳的繁中金句",
      "analysis_zh": "2-3句繁體中文剖析",
      "title_en": "原文標題",
      "url": "原文連結"
    }
  ]
}

要求：
1. news 精選 6 至 8 則去重後報導，平均涵蓋 headline / transfer / x；pundits 精選 3 則。
2. 譯名符合香港繁體中文足球習慣（曼聯、奧脫福、英超、費格遜、加利·尼維利、堅尼、史高斯等）。
3. 不可捏造未出現的比分或轉會結果，必須保留原始 url 與 image。
"@
}

function Parse-JsonText([string]$RawText) {
    $clean = $RawText.Trim()
    if ($clean -match '(?s)```(?:json)?\s*(\{.*\})\s*```') {
        $clean = $Matches[1]
    } elseif ($clean.IndexOf("{") -ge 0 -and $clean.LastIndexOf("}") -gt $clean.IndexOf("{")) {
        $clean = $clean.Substring($clean.IndexOf("{"), $clean.LastIndexOf("}") - $clean.IndexOf("{") + 1)
    }
    return ($clean | ConvertFrom-Json)
}

function Invoke-OpenAICompatCurator([string]$BaseUrl, [string]$ApiKey, [string]$Model, [string]$EditionDate, $RawNews, $RawPundits) {
    $prompt = Build-CuratorPrompt -EditionDate $EditionDate -RawNews $RawNews -RawPundits $RawPundits
    $endpoint = $BaseUrl.TrimEnd("/") + "/chat/completions"

    $bodyObj = @{
        model = $Model
        temperature = 0.3
        messages = @(
            @{ role = "system"; content = "你是專業香港繁體中文足球總編輯，只輸出合法 JSON。" },
            @{ role = "user"; content = $prompt }
        )
    }
    $bodyJson = $bodyObj | ConvertTo-Json -Depth 8
    $headers = @{
        "Authorization" = "Bearer $ApiKey"
        "Content-Type"  = "application/json; charset=utf-8"
        "HTTP-Referer"  = "https://localhost/red-devils-daily"
        "X-Title"       = "Red Devils Daily"
    }

    $resp = Invoke-RestMethod -Method Post -Uri $endpoint `
        -Headers $headers -Body ([System.Text.Encoding]::UTF8.GetBytes($bodyJson)) -TimeoutSec 90

    $textOut = $resp.choices[0].message.content
    if (-not $textOut) { throw "AI 端點未回傳文字內容" }
    return (Parse-JsonText $textOut)
}

function Invoke-GeminiCurator([string]$ApiKey, [string]$Model, [string]$EditionDate, $RawNews, $RawPundits, [bool]$UseSearch) {
    $prompt = Build-CuratorPrompt -EditionDate $EditionDate -RawNews $RawNews -RawPundits $RawPundits
    $bodyObj = @{
        model = $Model
        input = $prompt
        response_format = @{
            type      = "text"
            mime_type = "application/json"
        }
    }
    if ($UseSearch) {
        $bodyObj["tools"] = @(@{ type = "google_search" })
    }
    $bodyJson = $bodyObj | ConvertTo-Json -Depth 10
    $headers = @{
        "x-goog-api-key" = $ApiKey
        "Content-Type"   = "application/json; charset=utf-8"
        "Api-Revision"   = "2026-05-20"
    }
    $resp = Invoke-RestMethod -Method Post -Uri "https://generativelanguage.googleapis.com/v1beta/interactions" `
        -Headers $headers -Body ([System.Text.Encoding]::UTF8.GetBytes($bodyJson)) -TimeoutSec 90

    $textOut = $resp.output_text
    if (-not $textOut -and $resp.steps) {
        foreach ($step in $resp.steps) {
            if ($step.type -eq "model_output" -and $step.content) {
                foreach ($c in $step.content) {
                    if ($c.type -eq "text" -and $c.text) { $textOut = $c.text }
                }
            }
        }
    }
    if (-not $textOut) { throw "Gemini Interactions API 未回傳文字內容" }
    return (Parse-JsonText $textOut)
}

# ======================= MAIN =======================

Write-Host "=== 紅魔日報 Red Devils Daily 生成引擎 ($Date) ===" -ForegroundColor Red

if ($RenderOnly) {
    $existingJson = Join-Path $DataDir "$Date.json"
    if (-not (Test-Path $existingJson)) {
        throw "找不到指定日期的資料檔：$existingJson"
    }
    $ed = (Read-Utf8 $existingJson) | ConvertFrom-Json
    $archives = Update-ArchiveIndex -EditionDate $Date -Headline $ed.hero.title_zh -LegendId $ed.legend.id
    Rebuild-AllArchiveHtml $archives
    Write-Host "[完成] 已從 $existingJson 重新渲染 index.html 與 archive/$Date.html" -ForegroundColor Green
    if ($OpenBrowser) { Start-Process (Join-Path $RootDir "index.html") }
    exit 0
}

$envMap = Load-DotEnv (Join-Path $RootDir ".env")
$aiBaseUrl   = if ($env:AI_BASE_URL) { $env:AI_BASE_URL } elseif ($envMap["AI_BASE_URL"]) { $envMap["AI_BASE_URL"] } else { "" }
$aiApiKey    = if ($env:AI_API_KEY) { $env:AI_API_KEY } elseif ($envMap["AI_API_KEY"]) { $envMap["AI_API_KEY"] } else { "" }
$aiModel     = if ($env:AI_MODEL) { $env:AI_MODEL } elseif ($envMap["AI_MODEL"]) { $envMap["AI_MODEL"] } else { "" }
$geminiKey   = if ($env:GEMINI_API_KEY) { $env:GEMINI_API_KEY } elseif ($envMap["GEMINI_API_KEY"]) { $envMap["GEMINI_API_KEY"] } else { "" }
$geminiModel = if ($env:GEMINI_MODEL) { $env:GEMINI_MODEL } elseif ($envMap["GEMINI_MODEL"]) { $envMap["GEMINI_MODEL"] } else { "gemini-4-hydrogen" }
$enableSearch = ($envMap["ENABLE_GEMINI_SEARCH"] -ne "false")
$enableFreeTranslate = ($envMap["ENABLE_FREE_TRANSLATE"] -ne "false")

Write-Host "[1/4] 正在抓取香港繁中新聞、BBC、Guardian、Goal.com、LiveScore、Sky Sports 與 X 記者動態..." -ForegroundColor Cyan
$rawNews = @()
# 香港繁體中文原生新聞源（免翻譯即為地道繁中）
$rawNews += Fetch-RssItems "https://news.google.com/rss/search?q=%E6%9B%BC%E8%81%AF+when:3d&hl=zh-HK&gl=HK&ceid=HK:zh-Hant" "香港體育媒體" "headline" 4
# 英文權威來源
$rawNews += Fetch-RssItems "https://feeds.bbci.co.uk/sport/football/teams/manchester-united/rss.xml" "BBC Sport" "headline" 4
$rawNews += Fetch-RssItems "https://www.theguardian.com/football/manchester-united/rss" "The Guardian" "headline" 4
$rawNews += Fetch-RssItems "https://news.google.com/rss/search?q=site:goal.com+%22Manchester+United%22+when:4d&hl=en-GB&gl=GB&ceid=GB:en" "Goal.com" "transfer" 4
$rawNews += Fetch-RssItems "https://news.google.com/rss/search?q=(site:livescore.com+OR+site:skysports.com)+%22Manchester+United%22+when:4d&hl=en-GB&gl=GB&ceid=GB:en" "Sky / LiveScore" "headline" 3
$rawNews += Fetch-RssItems "https://news.google.com/rss/search?q=%22Manchester+United%22+(%22Fabrizio+Romano%22+OR+%22David+Ornstein%22+OR+%22Laurie+Whitwell%22+OR+transfer)+when:4d&hl=en-GB&gl=GB&ceid=GB:en" "X 名記動態" "x" 4

$rawPundits = Fetch-RssItems "https://news.google.com/rss/search?q=%22Manchester+United%22+(%22Gary+Neville%22+OR+%22Roy+Keane%22+OR+%22Paul+Scholes%22+OR+%22The+Athletic%22+OR+tactics)+when:7d&hl=en-GB&gl=GB&ceid=GB:en" "球評與戰術分析" "pundit" 5

Write-Host "      -> 共擷取新聞 $($rawNews.Count) 則、評論分析 $($rawPundits.Count) 則。" -ForegroundColor Gray

Write-Host "[2/4] 正在抓取英超最新賽程、比分與積分榜..." -ForegroundColor Cyan
$espn = Fetch-EspnStandingsAndFixtures

$existingArchives = @()
if (Test-Path $ArchiveIndexPath) {
    $parsedArc = (Read-Utf8 $ArchiveIndexPath) | ConvertFrom-Json
    if ($parsedArc -is [System.Array]) { $existingArchives = @($parsedArc) }
    elseif ($parsedArc) { $existingArchives = @($parsedArc) }
}
$legend = Select-LegendOfDay -EditionDate $Date -ArchiveList $existingArchives

$aiMode = ""
$curated = $null

if ($aiBaseUrl -and $aiApiKey -and $aiModel) {
    Write-Host "[3/4] 正在呼叫 OpenAI 相容 AI ($aiModel) 進行繁體中文深度編譯與去重..." -ForegroundColor Cyan
    try {
        $curated = Invoke-OpenAICompatCurator -BaseUrl $aiBaseUrl -ApiKey $aiApiKey -Model $aiModel `
            -EditionDate $Date -RawNews $rawNews -RawPundits $rawPundits
        $aiMode = "AI 深度編譯 ($aiModel)"
    } catch {
        Write-Warning "OpenAI 相容 AI 呼叫失敗，自動切換至免 Key 繁中翻譯模式：$($_.Exception.Message)"
    }
} elseif ($geminiKey) {
    Write-Host "[3/4] 正在呼叫 Gemini Interactions API ($geminiModel) 編譯繁中摘要..." -ForegroundColor Cyan
    try {
        $curated = Invoke-GeminiCurator -ApiKey $geminiKey -Model $geminiModel -EditionDate $Date `
            -RawNews $rawNews -RawPundits $rawPundits -UseSearch $enableSearch
        $aiMode = "Gemini AI 繁中編譯 ($geminiModel)"
    } catch {
        Write-Warning "Gemini API 呼叫失敗，自動切換至免 Key 繁中翻譯模式：$($_.Exception.Message)"
    }
} else {
    Write-Host "[3/4] 執行「免 API Key 自動繁中翻譯模式」（無需任何帳號或金鑰）..." -ForegroundColor Cyan
}

if ($curated) {
    $heroObj = $curated.hero
    $newsArr = @($curated.news)
    $punditArr = @($curated.pundits)
    $editorBrief = $curated.editor_brief
} else {
    $first = if ($rawNews.Count -gt 0) { $rawNews[0] } else {
        [PSCustomObject]@{ title_en = "曼聯每日新聞匯總"; summary_en = "最新奧脫福動態整理。"; source = "紅魔日報"; published = $Date; url = "https://www.manutd.com"; image = "" }
    }
    $heroTitleZh = if ($enableFreeTranslate) { Translate-ToZhHant $first.title_en } else { $first.title_en }
    $heroSumZh   = if ($enableFreeTranslate) { Translate-ToZhHant $first.summary_en } else { $first.summary_en }

    $heroObj = [PSCustomObject]@{
        badge      = "今日頭條"
        source     = $first.source
        published  = $first.published
        title_zh   = $heroTitleZh
        summary_zh = $heroSumZh
        title_en   = if ($first.title_en -ne $heroTitleZh) { $first.title_en } else { "" }
        url        = $first.url
        image      = if ($first.image) { $first.image } else { "assets/hero-old-trafford.jpg" }
    }

    $newsArr = @()
    foreach ($n in ($rawNews | Select-Object -Skip 1 -First 8)) {
        $tZh = if ($enableFreeTranslate) { Translate-ToZhHant $n.title_en } else { $n.title_en }
        $sZh = if ($enableFreeTranslate) { Translate-ToZhHant $n.summary_en } else { $n.summary_en }
        $newsArr += [PSCustomObject]@{
            category   = $n.category
            source     = $n.source
            published  = $n.published
            title_zh   = $tZh
            summary_zh = $sZh
            title_en   = if ($n.title_en -ne $tZh) { $n.title_en } else { "" }
            url        = $n.url
            image      = $n.image
        }
    }

    $punditArr = @()
    foreach ($p in ($rawPundits | Select-Object -First 3)) {
        $qZh = if ($enableFreeTranslate) { Translate-ToZhHant $p.title_en } else { $p.title_en }
        $aZh = if ($enableFreeTranslate) { Translate-ToZhHant $p.summary_en } else { $p.summary_en }
        $punditArr += [PSCustomObject]@{
            pundit      = $p.source
            initials    = "MU"
            outlet      = $p.source
            published   = $p.published
            tag         = "球評焦點"
            quote_zh    = $qZh
            analysis_zh = $aZh
            title_en    = if ($p.title_en -ne $qZh) { $p.title_en } else { "" }
            url         = $p.url
        }
    }

    $editorBrief = "今日紅魔焦點：$heroTitleZh。以下為您精選最新曼聯動態、賽程積分、球評觀點及今日昔日名宿專欄。"
}

$dtObj = [DateTime]::ParseExact($Date, "yyyy-MM-dd", $null)
$weekdays = @("日","一","二","三","四","五","六")
$dateDisplay = "$($dtObj.Year) 年 $($dtObj.Month) 月 $($dtObj.Day) 日（星期$($weekdays[[int]$dtObj.DayOfWeek])）"

$editionObj = [PSCustomObject]@{
    date              = $Date
    date_display      = $dateDisplay
    generated_at      = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    ai_mode           = $aiMode
    editor_brief      = $editorBrief
    hero              = $heroObj
    featured_match    = $espn.featured_match
    last_result       = $espn.last_result
    recent_form       = @($espn.recent_form)
    news              = @($newsArr)
    pundits           = @($punditArr)
    upcoming_fixtures = @($espn.upcoming)
    standings         = @($espn.standings)
    standings_note    = "英超最新積分"
    legend            = $legend
}

Write-Host "[4/4] 正在儲存日報資料、更新歷史存檔與產出 HTML 網頁..." -ForegroundColor Cyan
$editionJsonPath = Join-Path $DataDir "$Date.json"
Write-Utf8 $editionJsonPath ($editionObj | ConvertTo-Json -Depth 12)
$archives = Update-ArchiveIndex -EditionDate $Date -Headline $heroObj.title_zh -LegendId $legend.id
Rebuild-AllArchiveHtml $archives

Write-Host "✅ 完成！已更新：" -ForegroundColor Green
Write-Host "   最新首頁：$(Join-Path $RootDir 'index.html')"
Write-Host "   歷史存檔：$(Join-Path $ArchiveDir "$Date.html")"
Write-Host "   今日名宿：$($legend.name_zh) ($($legend.name_en))"

if ($OpenBrowser) {
    Start-Process (Join-Path $RootDir "index.html")
}
