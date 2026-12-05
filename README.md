# 紅魔日報 Red Devils Daily — 曼聯每日新聞與名宿專欄網頁系統

這是一套專為曼聯球迷打造的每日新聞、轉會、賽程積分、評論員分析與**昔日曼聯球員簡述及趣事**自動化 HTML 網頁生成器，採用曼聯經典紅黑金現代媒體視覺風格（支援深色／淺色主題切換與手機／電腦 RWD）。

---

## 📁 專案結構

```text
Manchester United/
├── index.html                    # 最新一期曼聯日報首頁（直接雙擊用瀏覽器開啟）
├── 更新今日曼聯日報.bat            # 雙擊即可一鍵抓取最新新聞並更新網頁（免安裝 Python）
├── .env.example                  # Gemini API Key 設定範本（複製為 .env 使用）
├── archive/
│   └── 2026-12-05.html           # 歷史日報存檔頁（可於網頁右上角下拉選單隨時切換）
├── data/
│   ├── 2026-12-05.json           # 每日結構化新聞與賽事資料
│   ├── archive_index.json        # 歷史日報索引（自動維護）
│   └── legends.json              # 內建 24 位昔日曼聯傳奇球員簡介與趣事資料庫
├── assets/
│   ├── hero-old-trafford.jpg     # 奧脫福夜戰主視覺配圖
│   ├── cover-news.jpg            # 新聞備用視覺配圖
│   ├── cover-pundits.svg         # 評論員與戰術專欄橫幅
│   ├── cover-legend.jpg          # 昔日名宿復古球衣配圖
│   └── crest-red-devil.svg       # 紅魔日報徽章
├── templates/
│   └── daily_template.html       # 紅黑金現代運動媒體 HTML 範本
└── scripts/
    ├── update_daily.ps1          # Windows 原生免安裝 PowerShell 自動化引擎
    └── generate_daily.py         # Python + 官方 google-genai SDK 引擎（選用）
```

---

## 🚀 快速開始

### 1. 立即瀏覽今日首發版
直接雙擊專案資料夾內的 **`index.html`**，即可用 Chrome / Edge / Safari 瀏覽今日（2026-12-05）的繁體中文紅魔日報。

### 2. AI 整理與繁中翻譯設定（完全不需 Google AI Studio！）
系統已內建 **「免 API Key 自動繁中翻譯模式」**，即使完全不設定任何 API Key，直接雙擊 `更新今日曼聯日報.bat` 也能抓取香港繁中新聞源並自動把英文報導翻譯成繁體中文！

如果你希望進一步享有 AI 自動去重、撰寫「總編導語」與更地道的香港足球術語摘要，可以任選以下**香港免 VPN 可用**的替代平台，將 `.env.example` 複製成 `.env` 並填入：

| 平台 | 費用／特色 | `.env` 設定範例 |
| :--- | :--- | :--- |
| **免 API Key（預設）** | 100% 免費、零設定 | 直接留空，保持 `ENABLE_FREE_TRANSLATE=true` |
| **OpenRouter** | 香港免 VPN、提供免費模型額度（`openrouter.ai/keys`） | `AI_BASE_URL=https://openrouter.ai/api/v1`<br>`AI_MODEL=qwen/qwen3-32b:free` |
| **Groq** | 免費額度充足、生成極快（`console.groq.com/keys`） | `AI_BASE_URL=https://api.groq.com/openai/v1`<br>`AI_MODEL=llama-3.3-70b-versatile` |
| **DeepSeek** | 香港直連、繁中體育語感極佳、超低價（`platform.deepseek.com`） | `AI_BASE_URL=https://api.deepseek.com/v1`<br>`AI_MODEL=deepseek-chat` |
| **GitHub Models** | 免費 GitHub 帳號產生 PAT 即可用 | `AI_BASE_URL=https://models.github.ai/inference`<br>`AI_MODEL=openai/gpt-4.1-mini` |
| **本機 Ollama** | 100% 免費離線跑在自己電腦（`ollama.com`） | `AI_BASE_URL=http://localhost:11434/v1`<br>`AI_API_KEY=ollama`<br>`AI_MODEL=qwen2.5:7b` |

### 3. 手動更新每日日報（免安裝任何程式）
每天想更新新聞時，直接**雙擊 `更新今日曼聯日報.bat`**！
腳本會自動完成：
1. 從 **BBC Sport、The Guardian、Google News（涵蓋 Goal.com、LiveScore、Sky Sports、The Athletic 及 X 記者 Fabrizio Romano / David Ornstein / Laurie Whitwell 動態）** 抓取最新曼聯新聞與原文配圖。
2. 從免費公開 **ESPN 英超接口** 抓取最新比分、未來賽程、近 5 場走勢與英超積分榜。
3. 從 `data/legends.json` 自動挑選一位**近期未重複的昔日曼聯名宿**及其趣事。
4. 自動以「免 API Key 繁中翻譯」或你在 `.env` 設定的 AI（OpenRouter / Groq / DeepSeek / GitHub Models / Ollama）整理繁體中文標題、摘要與球評精選。
5. 自動保存 `archive/YYYY-MM-DD.html` 歷史存檔、同步更新所有舊期網頁的日期切換選單，並覆寫最新 `index.html` 後自動打開瀏覽器。

---

## 🌐 放上網供其他人看：GitHub Pages 全自動每日雲端更新（免費）

專案已內建 `.github/workflows/daily-update.yml`，設定完成後**就算電腦關機**，GitHub 每天香港時間 **08:00** 都會自動抓取最新曼聯新聞並發布上線。

### 上線步驟（約 3 分鐘）
1. 前往 [GitHub](https://github.com/new) 建立一個新的 **Public（公開）** 倉庫（例如 `manchester-united-daily`），不要勾選 Initialize with README。
2. 將本資料夾所有檔案上傳到該倉庫的 `main` 分支（⚠️ **切勿上傳 `.env`**，Git 會自動透過 `.gitignore` 忽略它；若用手動網頁上傳請跳過 `.env`）。
3. 進入倉庫 **Settings → Pages**：
   - 在 **Build and deployment → Source** 選擇 **GitHub Actions**。
4. （選用，建議）進入 **Settings → Secrets and variables → Actions → New repository secret**：
   - **Name**：`OPENROUTER_API_KEY`
   - **Secret**：貼上你的 OpenRouter 金鑰（`sk-or-v1-...`）
   - 若暫時不設，雲端依然會自動以「香港繁中新聞源＋免費自動翻譯」運作。
5. 進入 **Actions** 分頁，點選 **Red Devils Daily — 每日自動更新與發布 GitHub Pages** → 按 **Run workflow** 立即測試一次，完成後即可透過 `https://你的GitHub帳號.github.io/manchester-united-daily/` 分享給所有人看！

---

## ⏰ 日後設定「每日全自動更新」（Windows 工作排程器）

如果你想讓電腦每天早上（例如 **08:30**）自動在背景產生最新一期紅魔日報，只需在 PowerShell 貼上並執行以下指令即可註冊排程：

```powershell
$ScriptDir = (Get-Location).Path
$Action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptDir\scripts\update_daily.ps1`""
$Trigger = New-ScheduledTaskTrigger -Daily -At 8:30AM
Register-ScheduledTask -TaskName "RedDevilsDailyUpdate" -Action $Action -Trigger $Trigger -Description "每日自動更新紅魔日報曼聯新聞 HTML" -Force
```

> 如日後想取消自動排程，執行 `Unregister-ScheduledTask -TaskName "RedDevilsDailyUpdate" -Confirm:$false` 即可。

---

## 🐍 使用 Python 版本（選用）

如果你有安裝 Python 3.10+ 或計劃日後部署到 GitHub Actions / GitHub Pages，可使用 `scripts/generate_daily.py`：

```bash
pip install -r requirements.txt
python scripts/generate_daily.py
```

---

## ℹ️ 資料來源與技術備註
- **X.com 與反爬蟲處理**：由於 X.com 禁止未付費 API 直接爬取時間線，本系統透過 Google News RSS（中英文來源並行）定向檢索知名跟隊記者（Fabrizio Romano、David Ornstein、Laurie Whitwell 等）的最新報導，並提供一鍵直達 X.com 即時搜尋連結。
- **圖片防破圖機制**：腳本會自動擷取 RSS 媒體圖片及文章頁的 `og:image`，若來源網站封鎖外部引用，網頁會自動無縫切換至本地 `assets/` 專屬紅魔視覺配圖。
- **新增自訂昔日名宿**：隨時可編輯 `data/legends.json` 加入更多你喜歡的紅魔球員與趣事。
