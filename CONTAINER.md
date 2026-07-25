# 在 Windows / Linux 使用 Docker Compose 測試 sonatypeiq-mcp

這份 Compose 設定可在 Linux Docker Engine、Windows Docker Desktop、Rancher Desktop，以及支援 Compose 規格的 Podman 環境使用。所有日常部署設定都集中在 `.env`；同一份 `.env`、`compose.yaml` 與映像可以在 Windows 開發環境和 Linux 部署環境間移動。

## 0. 主機需求

| 環境 | 必要項目 | 驗證腳本額外需求 |
|---|---|---|
| Windows 10/11 | Docker Desktop 或 Rancher Desktop、Docker Compose v2、PowerShell 5.1 以上 | PowerShell |
| Linux | Docker Engine、Docker Compose plugin v2、Bash | `curl`、Python 3、`base64` |

先確認主機可使用 Compose v2：

```sh
docker version
docker compose version
```

Linux 若出現 Docker socket 權限錯誤，請依組織規範設定 Docker 權限，或在下列 Docker 指令前使用 `sudo`。加入 `docker` 群組等同授予主機上的高權限，應先經過安全評估。

## 1. 建立環境設定

Linux：

```sh
cp .env.example .env
```

Windows PowerShell：

```powershell
Copy-Item .env.example .env
```

編輯 `.env`，至少設定 Sonatype IQ 位址與一種認證方式：

```dotenv
SONATYPE_IQ_URL=https://iq.example.com
SONATYPE_IQ_USERNAME=your-username
SONATYPE_IQ_PASSWORD='your-password'
```

`SONATYPE_IQ_URL` 應是 Sonatype IQ / Lifecycle 的根位址，不要在結尾加 `/`。若密碼含有 `$`、`#`、空白或反斜線，請用單引號包住。

除了帳號密碼，也可以直接提供完整的 HTTP Authorization 值：

```dotenv
SONATYPE_IQ_AUTHORIZATION='Basic dXNlcjpwYXNz'
```

或：

```dotenv
SONATYPE_IQ_AUTHORIZATION='Bearer eyJ...'
```

`SONATYPE_IQ_AUTHORIZATION` 有值時會優先於帳號密碼。後端 OIDC、前端 OIDC、Cookie、Proxy、OpenTelemetry 與其他選項都已列在 `.env.example`。

若所在環境使用 Zscaler 或其他企業 CA 檢查 HTTPS，請將 DER 格式的根憑證轉成單行 base64，填入 `ADDITIONAL_CA_CERT_BASE64`。該憑證會同時加入建置階段及最終 runtime 映像的信任庫。

Linux：

```sh
base64 -w 0 company-root-ca.der
```

Windows PowerShell：

```powershell
[Convert]::ToBase64String(
  [IO.File]::ReadAllBytes((Resolve-Path .\company-root-ca.der))
)
```

請只把輸出值放進本機 `.env`，不要提交含帳密或企業憑證的 `.env`。

## 2. 建置並啟動

Windows PowerShell 與 Linux 使用相同指令：

```sh
docker compose up -d --build
docker compose ps
```

預設只綁定本機介面：

- MCP endpoint：`http://localhost:8080/mcp`
- 健康檢查：`http://localhost:9991/health`
- Prometheus metrics：`http://localhost:9991/metrics`

若要讓其他機器連線，將 `.env` 的 `MCP_BIND_ADDRESS` 改成 `0.0.0.0`，並另外設定主機防火牆與前端 OIDC 或可信任的反向代理。Linux 正式環境建議由 TLS 反向代理對外服務，不要直接將未驗證的 MCP HTTP port 暴露到網際網路。

## 3. 控制哪些 MCP tools 可以被呼叫

所有設定都在 `.env`：

```dotenv
MCP_REGISTER_ALL_TOOLS=false
MCP_TOOL_INCLUDES=GetApplications,GetApplication,GetOrganizations,GetOrganization
MCP_TOOL_EXCLUDES=
```

名稱區分大小寫，並使用逗號分隔。規則如下：

| 設定 | 結果 | 適用情境 |
|---|---|---|
| `MCP_REGISTER_ALL_TOOLS=false`，設定 `MCP_TOOL_INCLUDES` | 只開放白名單 | 正式環境與初次測試，建議 |
| `MCP_REGISTER_ALL_TOOLS=true`，設定 `MCP_TOOL_EXCLUDES` | 開放全部，但移除黑名單 | 已完整審查所有 tools |
| `MCP_REGISTER_ALL_TOOLS=false`，兩個清單皆空 | 不開放任何 native tool | 暫停所有 native tool |
| `MCP_REGISTER_ALL_TOOLS=true`，兩個清單皆空 | 開放全部 252 個 tools | 僅限隔離測試環境 |

### 建議：先使用唯讀白名單

```dotenv
MCP_REGISTER_ALL_TOOLS=false
MCP_TOOL_INCLUDES=GetApplications,GetApplication,GetOrganizations,GetOrganization,GetRoles
MCP_TOOL_EXCLUDES=
```

這樣 `AddApplication`、`DeleteApplication`、`UpdateApplication` 等未列出的 tool 不會註冊到 MCP server，MCP client 看不到也無法呼叫。

### 開放全部，但封鎖指定寫入功能

```dotenv
MCP_REGISTER_ALL_TOOLS=true
MCP_TOOL_INCLUDES=
MCP_TOOL_EXCLUDES=AddApplication,DeleteApplication,UpdateApplication,MoveApplication
```

黑名單比較容易漏掉新的危險 tool，因此正式環境仍建議使用白名單。

### 暫停所有 native tools

```dotenv
MCP_REGISTER_ALL_TOOLS=false
MCP_TOOL_INCLUDES=
MCP_TOOL_EXCLUDES=
```

修改後重新建立容器：

```sh
docker compose up -d --force-recreate
```

透過真正的 MCP `tools/list` 列出目前實際開放的 tools。

Windows PowerShell：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\verify-mcp.ps1 `
  -ListTools
```

Linux：

```sh
bash tests/verify-mcp.sh --list-tools
```

`MCP_TOOL_INCLUDES` 與 `MCP_TOOL_EXCLUDES` 不可包含同一個名稱。名稱拼錯或使用不存在的 tool 時，server 會拒絕啟動並在 log 顯示錯誤，避免錯誤的黑名單讓危險功能繼續暴露：

```sh
docker compose logs sonatypeiq-mcp
```

請注意：MCP tool 白名單不是 Sonatype IQ 權限的替代品。正式環境仍應使用 IQ 端的低權限專用帳號。

## 4. 驗證 MCP

驗證分為四層：原始碼測試、容器健康、MCP tool 存取政策，以及與真實 IQ REST API 的結果比對。

### 4.1 執行完整 Go 與 HTTP contract tests

不需要在主機安裝 Go，直接透過 Docker 執行：

```sh
docker compose -f compose.yaml -f compose.test.yaml build sonatypeiq-mcp
```

若主機有 `make`：

```sh
make test-container
```

測試目前會驗證：

- 252 個 registry entries 都有名稱、描述、有效 JSON Schema 與 handler。
- 所有 generated handlers 能處理正常回應、空參數與 upstream error。
- `GetApplications` 的 method、path、布林 query、多值 `publicId` query 與 Authorization。
- `GetApplication` 的 path parameter 映射。
- `AddApplication` 的 POST path、Content-Type 與 JSON body。
- MCP client 的 inbound Authorization 不會被轉送到 IQ，必須使用 backend credential。
- 白名單、黑名單、衝突、空清單、重複名稱與拼字錯誤。
- `.env` 的逗號分隔 `includes` / `excludes` 能正確解析。

### 4.2 驗證正在執行的容器與 tool 政策

Windows PowerShell：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\verify-mcp.ps1 `
  -ExpectedToolCount 5 `
  -RequiredTools GetApplications,GetApplication,GetOrganizations,GetOrganization,GetRoles `
  -ForbiddenTools AddApplication,DeleteApplication,UpdateApplication
```

Linux：

```sh
bash tests/verify-mcp.sh \
  --expected-tool-count 5 \
  --required-tools GetApplications,GetApplication,GetOrganizations,GetOrganization,GetRoles \
  --forbidden-tools AddApplication,DeleteApplication,UpdateApplication
```

此測試會執行：

1. `/health`。
2. MCP `initialize`。
3. MCP `tools/list`。
4. 預期數量、必要 tools 與禁止 tools 檢查。

若目前開放全部 tools，可先執行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\verify-mcp.ps1 `
  -ExpectedToolCount 252
```

Linux：

```sh
bash tests/verify-mcp.sh --expected-tool-count 252
```

若使用非預設 port，可在 Windows 傳入 `-McpEndpoint`、`-ManagementEndpoint`，或在 Linux 傳入 `--mcp-endpoint`、`--management-endpoint`。兩份腳本執行相同的 MCP 驗收流程。

### 4.3 與真實 Sonatype IQ REST API 比對

先使用具有唯讀權限的 IQ 測試帳號，並確定白名單包含 `GetApplications`：

Windows PowerShell：

```powershell
$env:SONATYPE_IQ_URL = "https://iq.example.com"
$env:SONATYPE_IQ_USERNAME = "readonly-test-user"
$env:SONATYPE_IQ_PASSWORD = "your-password"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\verify-mcp.ps1 `
  -CompareApplications `
  -RequiredTools GetApplications `
  -ForbiddenTools AddApplication,DeleteApplication
```

Linux：

```sh
export SONATYPE_IQ_URL='https://iq.example.com'
export SONATYPE_IQ_USERNAME='readonly-test-user'
export SONATYPE_IQ_PASSWORD='your-password'

bash tests/verify-mcp.sh \
  --compare-applications \
  --required-tools GetApplications \
  --forbidden-tools AddApplication,DeleteApplication
```

這會同時：

- 透過 MCP 呼叫 `GetApplications`。
- 直接呼叫 IQ 的 `GET /api/v2/applications?includeCategories=true`。
- 依 application ID 排序後比較完整 JSON。

若兩邊不同，測試會失敗。測試前應確認專案使用的 API 定義與實際 IQ Server 版本一致；官方入口為 [Sonatype API Reference](https://help.sonatype.com/en/api-reference-landing-page.html)。

### 4.4 基礎手動驗證

Linux：

```sh
curl http://localhost:9991/health
```

Windows PowerShell：

```powershell
Invoke-RestMethod http://localhost:9991/health
```

預期回應：

```text
ok
```

Linux 使用專案內附的 Bash client 列出 MCP tools：

```sh
MCP_SERVER_ENDPOINT=http://localhost:8080/mcp ./mcpclient.sh list-tools
```

若檔案沒有 executable bit，可改用：

```sh
MCP_SERVER_ENDPOINT=http://localhost:8080/mcp bash mcpclient.sh list-tools
```

Windows 請使用 `verify-mcp.ps1`，或在 WSL / Git Bash 執行 `mcpclient.sh`。兩個 OS 也都可以直接把支援 Streamable HTTP 的 MCP client 指向 `http://localhost:8080/mcp`。

查看啟動紀錄：

```sh
docker compose logs -f sonatypeiq-mcp
```

### 驗收標準

- 容器狀態為 `healthy`。
- 原始碼與 contract tests 全部通過。
- `tools/list` 只出現 `.env` 允許的 tools。
- 禁止 tools 無法被列出或呼叫。
- 唯讀 MCP 呼叫與直接 IQ REST API 回傳一致。
- 寫入與刪除 tools 只在可拋棄的測試 organization/application 驗證。
- 正式 IQ 帳號權限不得高於已開放 tools 所需權限。

目前的 contract tests 覆蓋共用 HTTP 傳輸及代表性的 GET、POST、path、query、body、auth 行為；它們不代表已人工核對全部 252 個 endpoint 與每一個 IQ Server 版本。升級 IQ 或重新生成 tools 後，應重新執行測試並針對重要 API 增加 live parity case。

## 5. 從 Windows 移轉到 Linux

1. 將 Git repository 複製或 clone 到 Linux；不要傳送含正式密碼的開發機 `.env`。
2. 在 Linux 從 `.env.example` 重新建立 `.env`，透過安全的 secrets 管理流程填入正式憑證。
3. 執行 `docker compose config --quiet`，確認 Compose 與環境變數語法有效。
4. 執行完整容器測試，再以 `docker compose up -d --build` 啟動。
5. 執行 `bash tests/verify-mcp.sh` 驗證健康狀態及工具政策。
6. 確認主機防火牆、TLS 反向代理、IQ 低權限服務帳號、log rotation 與備份政策。

專案的 `.gitattributes` 會讓 `.sh`、Dockerfile、Makefile 與 Compose YAML 在 Windows checkout 後仍使用 Linux 相容的 LF。映像建置也會明確設定 entrypoint 的 executable 權限。

日常狀態與下載資料存放在 Compose named volume，不依賴 Windows drive letter 或 Linux 主機絕對路徑。可用下列指令查看實際 volume：

```sh
docker volume ls
docker compose config --volumes
```

請勿把 Windows 路徑（例如 `C:\data`）寫進準備在 Linux 使用的 `.env`。如果未來新增 bind mount，Windows 與 Linux 應分別使用適合該主機的路徑，或以 Compose override 檔分開管理。

## 常用管理

套用 `.env` 變更：

```sh
docker compose up -d
```

停止服務但保留下載資料：

```sh
docker compose down
```

停止服務並刪除持久化資料：

```sh
docker compose down -v
```

最後一個指令會永久刪除 Compose volume 內的下載與暫存資料。

## OpenTelemetry

Tracing exporter 必須在建置時選定。OTLP gRPC：

```dotenv
BUILD_TAGS=otel_grpc
OTEL_ENABLED=true
OTEL_PROTOCOL=grpc
OTEL_ENDPOINT=otel-collector:4317
```

OTLP HTTP/protobuf：

```dotenv
BUILD_TAGS=otel_http
OTEL_ENABLED=true
OTEL_PROTOCOL=http/protobuf
OTEL_ENDPOINT=http://otel-collector:4318
```

變更 `BUILD_TAGS` 後請重新執行：

```sh
docker compose build --no-cache
docker compose up -d
```
