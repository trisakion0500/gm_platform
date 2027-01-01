# ============================================================
# GM Platform API 전체 테스트
# ============================================================
# -SkipRagTests: RAG_ENABLED=false 환경(예: CI)에서 14B/14C/14D(rag_server 연동) 섹션을 건너뛴다.
# 기본값 false라 로컬 기본 실행 동작(전체 섹션 실행)은 그대로 유지된다.
param(
  [switch]$SkipRagTests,
  [int]$RequestTimeoutSec = 15
)
$BASE = "http://localhost:3000/api"
$PASS = 0
$FAIL = 0
$TS   = [int][System.DateTimeOffset]::UtcNow.ToUnixTimeSeconds()  # 재실행 충돌 방지

function Req($method, $path, $body = $null, $token = $null) {
  $headers = @{ "Content-Type" = "application/json" }
  if ($token) { $headers["Authorization"] = "Bearer $token" }
  try {
    $p = @{ Method = $method; Uri = "$BASE$path"; Headers = $headers; ErrorAction = "Stop"; TimeoutSec = $RequestTimeoutSec }
    if ($body) { $p["Body"] = ($body | ConvertTo-Json -Depth 10) }
    return Invoke-RestMethod @p
  } catch {
    $msg = $_.ErrorDetails.Message
    if ($msg) {
      # 응답은 받았다(4xx/5xx여도 서버는 살아있음) — JSON이 아니면(예: 라우트 미매칭 시 Express 기본
      # 404 HTML) 기존처럼 result=-1로 폴백해 Check()가 기대값과 비교해 FAIL 처리하게 둔다.
      try { return $msg | ConvertFrom-Json } catch {}
      return [PSCustomObject]@{ result = -1; message = $_.Exception.Message }
    }
    # ErrorDetails.Message가 아예 없다는 건 HTTP 응답 자체를 못 받았다는 뜻(연결 거부/타임아웃 등 네트워크
    # 레벨 실패) — 서버 프로세스가 죽었을 가능성이 높으므로, 나머지 수백 개 체크를 의미 없이 계속 돌리는
    # 대신 즉시 중단한다. CI 워크플로가 이 종료코드를 보고 서버 로그를 출력한다.
    Write-Host ""
    Write-Host "[FATAL] 서버 응답 없음 — 요청 실패: $method $path ($($_.Exception.Message))" -ForegroundColor Red
    Write-Host "  서버 프로세스가 중단되었거나 타임아웃된 것으로 보여 테스트를 즉시 종료합니다." -ForegroundColor Red
    exit 1
  }
}

function Check($label, $r, $expect = 0) {
  $actual = if ($null -ne $r.result) { [int]$r.result } else { -1 }
  if ($actual -eq $expect) {
    $script:PASS++
    Write-Host "  [PASS] $label" -ForegroundColor Green
  } else {
    $script:FAIL++
    Write-Host "  [FAIL] $label  (result=$actual, msg=$($r.message))" -ForegroundColor Red
  }
  return $r
}

# api-search 결과(data 배열)에 특정 api_code가 있는지/없는지 확인 (14C. API SEARCH 전용)
function CheckSearchContains($label, $r, $apiCode, $shouldContain) {
  $found = [bool]($r.data | Where-Object { $_.api_code -eq $apiCode })
  if ($found -eq $shouldContain) {
    $script:PASS++
    Write-Host "  [PASS] $label" -ForegroundColor Green
  } else {
    $script:FAIL++
    Write-Host "  [FAIL] $label  (found=$found, expected=$shouldContain, result=$($r.result), msg=$($r.message))" -ForegroundColor Red
  }
}

# log-audit-search 결과(data 배열)에 특정 log_audit_id가 있는지/없는지 확인 (14D. LOG AUDIT SEARCH 전용)
function CheckLogSearchContains($label, $r, $logAuditId, $shouldContain) {
  $found = [bool]($r.data | Where-Object { $_.log_audit_id -eq $logAuditId })
  if ($found -eq $shouldContain) {
    $script:PASS++
    Write-Host "  [PASS] $label" -ForegroundColor Green
  } else {
    $script:FAIL++
    Write-Host "  [FAIL] $label  (found=$found, expected=$shouldContain, result=$($r.result), msg=$($r.message))" -ForegroundColor Red
  }
}

# 실행 이력 응답의 특정 필드 값을 기대값과 비교 (13C. 멱등 키/다시 보내기 전용)
function CheckEq($label, $actual, $expected) {
  if ($actual -eq $expected) {
    $script:PASS++
    Write-Host "  [PASS] $label" -ForegroundColor Green
  } else {
    $script:FAIL++
    Write-Host "  [FAIL] $label  (actual=$actual, expected=$expected)" -ForegroundColor Red
  }
}

# Content-Type: application/json 헤더 없이, 본문도 없이 보낸다 — Req()는 이 헤더를 항상 붙이므로
# Express 5에서 req.body가 {}가 아니라 undefined가 되는 경로(2번 섹션의 Express 5 회귀 테스트 전용)는
# 이 헤더가 없을 때만 재현된다(헤더가 있으면 파싱 대상이라 본문이 비어도 {}로 채워짐).
function ReqNoBody($method, $path) {
  try {
    return Invoke-RestMethod -Method $method -Uri "$BASE$path" -ErrorAction Stop -TimeoutSec $RequestTimeoutSec
  } catch {
    $msg = $_.ErrorDetails.Message
    if ($msg) {
      try { return $msg | ConvertFrom-Json } catch {}
      return [PSCustomObject]@{ result = -1; message = $_.Exception.Message }
    }
    Write-Host ""
    Write-Host "[FATAL] 서버 응답 없음 — 요청 실패: $method $path ($($_.Exception.Message))" -ForegroundColor Red
    Write-Host "  서버 프로세스가 중단되었거나 타임아웃된 것으로 보여 테스트를 즉시 종료합니다." -ForegroundColor Red
    exit 1
  }
}

function Section($title) {
  Write-Host ""
  Write-Host "================================================================" -ForegroundColor Cyan
  Write-Host "  $title" -ForegroundColor Cyan
  Write-Host "================================================================" -ForegroundColor Cyan
}

# ============================================================
# 1. AUTH - 로그인
# ============================================================
Section "1. AUTH / 로그인"

$r = Check "로그인 성공 #1" (Req POST /auth/login @{ login_id="sa"; password="1234" })
$TOKEN   = $r.data.access_token
$REFRESH = $r.data.refresh_token

Check "로그인 성공 #2" (Req POST /auth/login @{ login_id="sa"; password="1234" })
Check "로그인 성공 #3" (Req POST /auth/login @{ login_id="sa"; password="1234" })
Check "로그인 실패 - 잘못된 비밀번호 #1" (Req POST /auth/login @{ login_id="sa"; password="wrong" })   10001
Check "로그인 실패 - 잘못된 비밀번호 #2" (Req POST /auth/login @{ login_id="sa"; password="WRONG" })   10001
Check "로그인 실패 - 잘못된 비밀번호 #3" (Req POST /auth/login @{ login_id="sa"; password="0000" })    10001
Check "로그인 실패 - 없는 계정 #1"       (Req POST /auth/login @{ login_id="nouser1"; password="1234" }) 10001
Check "로그인 실패 - 없는 계정 #2"       (Req POST /auth/login @{ login_id="nouser2"; password="1234" }) 10001
Check "로그인 실패 - 없는 계정 #3"       (Req POST /auth/login @{ login_id="nouser3"; password="1234" }) 10001

# ============================================================
# 2. AUTH - 내 정보 / Refresh / 토큰 없음
# ============================================================
Section "2. AUTH / me · refresh · 인증 오류"

Check "내 정보 조회 #1" (Req GET /auth/me $null $TOKEN)
Check "내 정보 조회 #2" (Req GET /auth/me $null $TOKEN)
Check "내 정보 조회 #3" (Req GET /auth/me $null $TOKEN)
Check "토큰 없이 me"    (Req GET /auth/me) 10004
Check "잘못된 토큰"     (Req GET /auth/me $null "invalid.token.here") 10004

# refresh는 access_token만 반환 — $REFRESH(refresh_token)는 갱신하지 않음
Check "Refresh #1" (Req POST /auth/refresh @{ refresh_token=$REFRESH })
Check          "Refresh #2" (Req POST /auth/refresh @{ refresh_token=$REFRESH })
Check          "Refresh #3" (Req POST /auth/refresh @{ refresh_token=$REFRESH })
# 3회 refresh 후 세션 JTI가 Refresh#3 기준으로 바뀌므로 재로그인으로 유효 토큰 재확보
$re    = Req POST /auth/login @{ login_id="sa"; password="1234" }
$TOKEN = $re.data.access_token

Check "Refresh 실패 - 잘못된 토큰 #1" (Req POST /auth/refresh @{ refresh_token="bad-1" }) 10008
Check "Refresh 실패 - 잘못된 토큰 #2" (Req POST /auth/refresh @{ refresh_token="bad-2" }) 10008
Check "Refresh 실패 - 잘못된 토큰 #3" (Req POST /auth/refresh @{ refresh_token="bad-3" }) 10008

# Express 5 업그레이드 회귀 테스트 — JSON Content-Type·본문 둘 다 없는 POST는 req.body가 undefined라
# TypeError(500)로 새지 않고 필수값 누락(30001)으로 처리되어야 한다(app.ts의 body undefined→{} 미들웨어)
Check "본문 없는 Refresh - req.body undefined 방어(Express 5) #1" (ReqNoBody POST /auth/refresh) 30001
Check "본문 없는 Refresh - req.body undefined 방어(Express 5) #2" (ReqNoBody POST /auth/refresh) 30001
Check "본문 없는 Refresh - req.body undefined 방어(Express 5) #3" (ReqNoBody POST /auth/refresh) 30001

# ============================================================
# 3. COMPANY
# ============================================================
Section "3. COMPANY"

$c1 = Check "회사 생성 #1" (Req POST /companies @{ company_code="TC1_$TS"; company_name="테스트회사1"; description="설명1" } $TOKEN)
Check "회사 생성 #2" (Req POST /companies @{ company_code="TC2_$TS"; company_name="테스트회사2"; description="설명2" } $TOKEN)
Check "회사 생성 #3" (Req POST /companies @{ company_code="TC3_$TS"; company_name="테스트회사3" } $TOKEN)
Check "회사 생성 실패 - 중복코드 #1" (Req POST /companies @{ company_code="TC1_$TS"; company_name="중복" } $TOKEN) 32001
Check "회사 생성 실패 - 중복코드 #2" (Req POST /companies @{ company_code="TC2_$TS"; company_name="중복" } $TOKEN) 32001
Check "회사 생성 실패 - 중복코드 #3" (Req POST /companies @{ company_code="TC3_$TS"; company_name="중복" } $TOKEN) 32001
Check "회사 생성 실패 - 코드 형식오류 #1" (Req POST /companies @{ company_code="bad code_$TS"; company_name="형식오류1" } $TOKEN) 30002
Check "회사 생성 실패 - 코드 형식오류 #2" (Req POST /companies @{ company_code="잘못된코드_$TS"; company_name="형식오류2" } $TOKEN) 30002
Check "회사 생성 실패 - 코드 형식오류 #3" (Req POST /companies @{ company_code="bad@code!_$TS"; company_name="형식오류3" } $TOKEN) 30002
Check "회사 생성 실패 - 코드 길이초과 #1" (Req POST /companies @{ company_code="TOOLONGCODE1234567890"; company_name="길이초과1" } $TOKEN) 30002
Check "회사 생성 실패 - 코드 길이초과 #2" (Req POST /companies @{ company_code="TOOLONGCODE1234567890"; company_name="길이초과2" } $TOKEN) 30002
Check "회사 생성 실패 - 코드 길이초과 #3" (Req POST /companies @{ company_code="TOOLONGCODE1234567890"; company_name="길이초과3" } $TOKEN) 30002
Check "회사 생성 실패 - 회사명 길이초과 #1" (Req POST /companies @{ company_code="LN1_$TS"; company_name=("A" * 101) } $TOKEN) 30002
Check "회사 생성 실패 - 회사명 길이초과 #2" (Req POST /companies @{ company_code="LN2_$TS"; company_name=("A" * 101) } $TOKEN) 30002
Check "회사 생성 실패 - 회사명 길이초과 #3" (Req POST /companies @{ company_code="LN3_$TS"; company_name=("A" * 101) } $TOKEN) 30002
Check "회사 생성 실패 - 설명 길이초과 #1" (Req POST /companies @{ company_code="LD1_$TS"; company_name="설명초과1"; description=("A" * 1001) } $TOKEN) 30002
Check "회사 생성 실패 - 설명 길이초과 #2" (Req POST /companies @{ company_code="LD2_$TS"; company_name="설명초과2"; description=("A" * 1001) } $TOKEN) 30002
Check "회사 생성 실패 - 설명 길이초과 #3" (Req POST /companies @{ company_code="LD3_$TS"; company_name="설명초과3"; description=("A" * 1001) } $TOKEN) 30002

$CID = $c1.data.company_id

Check "회사 목록 조회 #1" (Req GET "/companies?page=1&page_size=20" $null $TOKEN)
Check "회사 목록 조회 #2" (Req GET "/companies?page=1&page_size=50" $null $TOKEN)
Check "회사 목록 조회 #3" (Req GET "/companies?page=1&page_size=20&status=1" $null $TOKEN)
Check "회사 목록 조회 - page_size=30 #1" (Req GET "/companies?page=1&page_size=30" $null $TOKEN)
Check "회사 목록 조회 - page_size=30 #2" (Req GET "/companies?page=1&page_size=30" $null $TOKEN)
Check "회사 목록 조회 - page_size=30 #3" (Req GET "/companies?page=1&page_size=30" $null $TOKEN)
Check "헤더 활성 회사/프로젝트 조회 #1" (Req GET "/companies/active-header-data" $null $TOKEN)
Check "헤더 활성 회사/프로젝트 조회 #2" (Req GET "/companies/active-header-data" $null $TOKEN)
Check "헤더 활성 회사/프로젝트 조회 #3" (Req GET "/companies/active-header-data" $null $TOKEN)
Check "회사 단건 조회 #1" (Req GET /companies/$CID $null $TOKEN)
Check "회사 단건 조회 #2" (Req GET /companies/$CID $null $TOKEN)
Check "회사 단건 조회 #3" (Req GET /companies/$CID $null $TOKEN)
Check "회사 단건 - 없는 ID #1" (Req GET /companies/99991 $null $TOKEN) 31001
Check "회사 단건 - 없는 ID #2" (Req GET /companies/99992 $null $TOKEN) 31001
Check "회사 단건 - 없는 ID #3" (Req GET /companies/99993 $null $TOKEN) 31001
Check "회사 수정 #1" (Req PATCH /companies/$CID @{ company_name="수정회사1" } $TOKEN)
Check "회사 수정 #2" (Req PATCH /companies/$CID @{ description="수정설명" } $TOKEN)
Check "회사 수정 #3" (Req PATCH /companies/$CID @{ company_name="최종수정1" } $TOKEN)
Check "회사 수정 실패 - 코드 형식오류 #1" (Req PATCH /companies/$CID @{ company_code="bad code_$TS" } $TOKEN) 30002
Check "회사 수정 실패 - 코드 형식오류 #2" (Req PATCH /companies/$CID @{ company_code="잘못된코드_$TS" } $TOKEN) 30002
Check "회사 수정 실패 - 코드 형식오류 #3" (Req PATCH /companies/$CID @{ company_code="bad@code!_$TS" } $TOKEN) 30002
Check "회사 수정 실패 - 코드 길이초과 #1" (Req PATCH /companies/$CID @{ company_code="TOOLONGCODE1234567890" } $TOKEN) 30002
Check "회사 수정 실패 - 코드 길이초과 #2" (Req PATCH /companies/$CID @{ company_code="TOOLONGCODE1234567890" } $TOKEN) 30002
Check "회사 수정 실패 - 코드 길이초과 #3" (Req PATCH /companies/$CID @{ company_code="TOOLONGCODE1234567890" } $TOKEN) 30002
Check "회사 수정 실패 - 회사명 길이초과 #1" (Req PATCH /companies/$CID @{ company_name=("A" * 101) } $TOKEN) 30002
Check "회사 수정 실패 - 회사명 길이초과 #2" (Req PATCH /companies/$CID @{ company_name=("A" * 101) } $TOKEN) 30002
Check "회사 수정 실패 - 회사명 길이초과 #3" (Req PATCH /companies/$CID @{ company_name=("A" * 101) } $TOKEN) 30002
Check "회사 수정 실패 - 설명 길이초과 #1" (Req PATCH /companies/$CID @{ description=("A" * 1001) } $TOKEN) 30002
Check "회사 수정 실패 - 설명 길이초과 #2" (Req PATCH /companies/$CID @{ description=("A" * 1001) } $TOKEN) 30002
Check "회사 수정 실패 - 설명 길이초과 #3" (Req PATCH /companies/$CID @{ description=("A" * 1001) } $TOKEN) 30002

# ============================================================
# 4. PROJECT
# ============================================================
Section "4. PROJECT"

$p1 = Check "프로젝트 생성 #1" (Req POST /projects @{ company_id=$CID; project_code="PJ1_$TS"; project_name="프로젝트1"; api_base_url="http://api1.test.com" } $TOKEN)
$p2 = Check "프로젝트 생성 #2" (Req POST /projects @{ company_id=$CID; project_code="PJ2_$TS"; project_name="프로젝트2"; api_base_url="http://api2.test.com" } $TOKEN)
Check "프로젝트 생성 #3" (Req POST /projects @{ company_id=$CID; project_code="PJ3_$TS"; project_name="프로젝트3"; api_base_url="http://api3.test.com" } $TOKEN)
Check "프로젝트 생성 실패 - 중복코드 #1" (Req POST /projects @{ company_id=$CID; project_code="PJ1_$TS"; project_name="중복"; api_base_url="http://x.com" } $TOKEN) 32001
Check "프로젝트 생성 실패 - 중복코드 #2" (Req POST /projects @{ company_id=$CID; project_code="PJ2_$TS"; project_name="중복"; api_base_url="http://x.com" } $TOKEN) 32001
Check "프로젝트 생성 실패 - 중복코드 #3" (Req POST /projects @{ company_id=$CID; project_code="PJ3_$TS"; project_name="중복"; api_base_url="http://x.com" } $TOKEN) 32001
Check "프로젝트 생성 실패 - 코드 형식오류 #1" (Req POST /projects @{ company_id=$CID; project_code="bad code_$TS"; project_name="형식오류1"; api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 코드 형식오류 #2" (Req POST /projects @{ company_id=$CID; project_code="잘못된코드_$TS"; project_name="형식오류2"; api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 코드 형식오류 #3" (Req POST /projects @{ company_id=$CID; project_code="bad@code!_$TS"; project_name="형식오류3"; api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 코드 길이초과 #1" (Req POST /projects @{ company_id=$CID; project_code="TOOLONGCODE1234567890"; project_name="길이초과1"; api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 코드 길이초과 #2" (Req POST /projects @{ company_id=$CID; project_code="TOOLONGCODE1234567890"; project_name="길이초과2"; api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 코드 길이초과 #3" (Req POST /projects @{ company_id=$CID; project_code="TOOLONGCODE1234567890"; project_name="길이초과3"; api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 이름 길이초과 #1" (Req POST /projects @{ company_id=$CID; project_code="LN1_$TS"; project_name=("A" * 101); api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 이름 길이초과 #2" (Req POST /projects @{ company_id=$CID; project_code="LN2_$TS"; project_name=("A" * 101); api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - 이름 길이초과 #3" (Req POST /projects @{ company_id=$CID; project_code="LN3_$TS"; project_name=("A" * 101); api_base_url="http://x.com" } $TOKEN) 30002
Check "프로젝트 생성 실패 - URL 길이초과 #1" (Req POST /projects @{ company_id=$CID; project_code="LU1_$TS"; project_name="URL초과1"; api_base_url=("http://x.com/" + ("a" * 256)) } $TOKEN) 30002
Check "프로젝트 생성 실패 - URL 길이초과 #2" (Req POST /projects @{ company_id=$CID; project_code="LU2_$TS"; project_name="URL초과2"; api_base_url=("http://x.com/" + ("a" * 256)) } $TOKEN) 30002
Check "프로젝트 생성 실패 - URL 길이초과 #3" (Req POST /projects @{ company_id=$CID; project_code="LU3_$TS"; project_name="URL초과3"; api_base_url=("http://x.com/" + ("a" * 256)) } $TOKEN) 30002
Check "프로젝트 생성 실패 - 설명 길이초과 #1" (Req POST /projects @{ company_id=$CID; project_code="LD1_$TS"; project_name="설명초과1"; api_base_url="http://x.com"; description=("A" * 1001) } $TOKEN) 30002
Check "프로젝트 생성 실패 - 설명 길이초과 #2" (Req POST /projects @{ company_id=$CID; project_code="LD2_$TS"; project_name="설명초과2"; api_base_url="http://x.com"; description=("A" * 1001) } $TOKEN) 30002
Check "프로젝트 생성 실패 - 설명 길이초과 #3" (Req POST /projects @{ company_id=$CID; project_code="LD3_$TS"; project_name="설명초과3"; api_base_url="http://x.com"; description=("A" * 1001) } $TOKEN) 30002

$PROJID  = $p1.data.project_id
$PROJID2 = $p2.data.project_id

Check "프로젝트 목록 조회 #1" (Req GET "/projects?page=1&page_size=20" $null $TOKEN)
Check "프로젝트 목록 조회 #2" (Req GET "/projects?page=1&page_size=50" $null $TOKEN)
Check "프로젝트 목록 조회 #3" (Req GET "/projects?page=1&page_size=20&company_id=$CID" $null $TOKEN)
Check "프로젝트 단건 조회 #1" (Req GET /projects/$PROJID $null $TOKEN)
Check "프로젝트 단건 조회 #2" (Req GET /projects/$PROJID $null $TOKEN)
Check "프로젝트 단건 조회 #3" (Req GET /projects/$PROJID $null $TOKEN)
Check "프로젝트 단건 - 없는 ID #1" (Req GET /projects/99991 $null $TOKEN) 31002
Check "프로젝트 단건 - 없는 ID #2" (Req GET /projects/99992 $null $TOKEN) 31002
Check "프로젝트 단건 - 없는 ID #3" (Req GET /projects/99993 $null $TOKEN) 31002
Check "프로젝트 수정 #1" (Req PATCH /projects/$PROJID @{ project_name="수정프로젝트1" } $TOKEN)
Check "프로젝트 수정 #2" (Req PATCH /projects/$PROJID @{ description="수정설명" } $TOKEN)
Check "프로젝트 수정 #3" (Req PATCH /projects/$PROJID @{ project_name="최종수정P1" } $TOKEN)
Check "프로젝트 수정 실패 - 코드 형식오류 #1" (Req PATCH /projects/$PROJID @{ project_code="bad code_$TS" } $TOKEN) 30002
Check "프로젝트 수정 실패 - 코드 형식오류 #2" (Req PATCH /projects/$PROJID @{ project_code="잘못된코드_$TS" } $TOKEN) 30002
Check "프로젝트 수정 실패 - 코드 형식오류 #3" (Req PATCH /projects/$PROJID @{ project_code="bad@code!_$TS" } $TOKEN) 30002
Check "프로젝트 수정 실패 - 코드 길이초과 #1" (Req PATCH /projects/$PROJID @{ project_code="TOOLONGCODE1234567890" } $TOKEN) 30002
Check "프로젝트 수정 실패 - 코드 길이초과 #2" (Req PATCH /projects/$PROJID @{ project_code="TOOLONGCODE1234567890" } $TOKEN) 30002
Check "프로젝트 수정 실패 - 코드 길이초과 #3" (Req PATCH /projects/$PROJID @{ project_code="TOOLONGCODE1234567890" } $TOKEN) 30002
Check "프로젝트 수정 실패 - 이름 길이초과 #1" (Req PATCH /projects/$PROJID @{ project_name=("A" * 101) } $TOKEN) 30002
Check "프로젝트 수정 실패 - 이름 길이초과 #2" (Req PATCH /projects/$PROJID @{ project_name=("A" * 101) } $TOKEN) 30002
Check "프로젝트 수정 실패 - 이름 길이초과 #3" (Req PATCH /projects/$PROJID @{ project_name=("A" * 101) } $TOKEN) 30002
# api_base_url은 PATCH /projects/:project_id/connection 전용으로 분리됨 (URL 길이초과 검증은 "7C. 프로젝트 연결정보 수정" 참고)
Check "프로젝트 수정 실패 - 설명 길이초과 #1" (Req PATCH /projects/$PROJID @{ description=("A" * 1001) } $TOKEN) 30002
Check "프로젝트 수정 실패 - 설명 길이초과 #2" (Req PATCH /projects/$PROJID @{ description=("A" * 1001) } $TOKEN) 30002
Check "프로젝트 수정 실패 - 설명 길이초과 #3" (Req PATCH /projects/$PROJID @{ description=("A" * 1001) } $TOKEN) 30002

# ============================================================
# 5. AUTH - 회원가입
# ============================================================
Section "5. AUTH / 회원가입"

$U1 = "tu1_$TS"; $U2 = "tu2_$TS"; $U3 = "tu3_$TS"
Check "회원가입 #1" (Req POST /auth/signup @{ company_id=$CID; login_id=$U1; password="test1234!"; user_name="테스트유저1"; email="t1_${TS}@test.com"; phone_number="010-0000-0001" })
Check "회원가입 #2" (Req POST /auth/signup @{ company_id=$CID; login_id=$U2; password="test1234!"; user_name="테스트유저2"; email="t2_${TS}@test.com"; phone_number="010-0000-0002" })
Check "회원가입 #3" (Req POST /auth/signup @{ company_id=$CID; login_id=$U3; password="test1234!"; user_name="테스트유저3"; email="t3_${TS}@test.com"; phone_number="010-0000-0003" })
Check "회원가입 실패 - 로그인ID 형식오류 #1" (Req POST /auth/signup @{ company_id=$CID; login_id="bad id_$TS"; password="test1234!"; user_name="형식오류1"; email="fmt1_${TS}@test.com"; phone_number="010-0000-0004" }) 30002
Check "회원가입 실패 - 로그인ID 형식오류 #2" (Req POST /auth/signup @{ company_id=$CID; login_id="잘못된아이디_$TS"; password="test1234!"; user_name="형식오류2"; email="fmt2_${TS}@test.com"; phone_number="010-0000-0005" }) 30002
Check "회원가입 실패 - 로그인ID 형식오류 #3" (Req POST /auth/signup @{ company_id=$CID; login_id="bad@id!_$TS"; password="test1234!"; user_name="형식오류3"; email="fmt3_${TS}@test.com"; phone_number="010-0000-0006" }) 30002
Check "회원가입 실패 - 중복 ID #1" (Req POST /auth/signup @{ company_id=$CID; login_id=$U1; password="test1234!"; user_name="중복"; email="dup1@test.com"; phone_number="010-0000-0007" }) 32001
Check "회원가입 실패 - 중복 ID #2" (Req POST /auth/signup @{ company_id=$CID; login_id=$U2; password="test1234!"; user_name="중복"; email="dup2@test.com"; phone_number="010-0000-0008" }) 32001
Check "회원가입 실패 - 중복 ID #3" (Req POST /auth/signup @{ company_id=$CID; login_id=$U3; password="test1234!"; user_name="중복"; email="dup3@test.com"; phone_number="010-0000-0009" }) 32001
Check "회원가입 실패 - 휴대폰번호 누락 #1" (Req POST /auth/signup @{ company_id=$CID; login_id="tuphone1_$TS"; password="test1234!"; user_name="폰누락1"; email="phone1_${TS}@test.com" }) 30001
Check "회원가입 실패 - 휴대폰번호 누락 #2" (Req POST /auth/signup @{ company_id=$CID; login_id="tuphone2_$TS"; password="test1234!"; user_name="폰누락2"; email="phone2_${TS}@test.com" }) 30001
Check "회원가입 실패 - 휴대폰번호 누락 #3" (Req POST /auth/signup @{ company_id=$CID; login_id="tuphone3_$TS"; password="test1234!"; user_name="폰누락3"; email="phone3_${TS}@test.com" }) 30001
Check "회원가입 실패 - 휴대폰번호 길이초과 #1" (Req POST /auth/signup @{ company_id=$CID; login_id="tulen1_$TS"; password="test1234!"; user_name="폰길이1"; email="len1_${TS}@test.com"; phone_number=("0" * 21) }) 30002
Check "회원가입 실패 - 휴대폰번호 길이초과 #2" (Req POST /auth/signup @{ company_id=$CID; login_id="tulen2_$TS"; password="test1234!"; user_name="폰길이2"; email="len2_${TS}@test.com"; phone_number=("0" * 21) }) 30002
Check "회원가입 실패 - 휴대폰번호 길이초과 #3" (Req POST /auth/signup @{ company_id=$CID; login_id="tulen3_$TS"; password="test1234!"; user_name="폰길이3"; email="len3_${TS}@test.com"; phone_number=("0" * 21) }) 30002
Check "가입 직후 로그인 차단 #1" (Req POST /auth/login @{ login_id=$U1; password="test1234!" }) 10005
Check "가입 직후 로그인 차단 #2" (Req POST /auth/login @{ login_id=$U2; password="test1234!" }) 10005
Check "가입 직후 로그인 차단 #3" (Req POST /auth/login @{ login_id=$U3; password="test1234!" }) 10005

# ============================================================
# 6. USER
# ============================================================
Section "6. USER"

Check "사용자 목록 조회 #1" (Req GET "/users?page=1&page_size=20" $null $TOKEN)
Check "사용자 목록 조회 #2" (Req GET "/users?page=1&page_size=50" $null $TOKEN)
Check "사용자 목록 조회 #3" (Req GET "/users?page=1&page_size=100" $null $TOKEN)

$ul    = Req GET "/users?page=1&page_size=100" $null $TOKEN
$USERS = $ul.data.items
$UID1  = ($USERS | Where-Object { $_.login_id -eq $U1 }).user_id
$UID2  = ($USERS | Where-Object { $_.login_id -eq $U2 }).user_id
$UID3  = ($USERS | Where-Object { $_.login_id -eq $U3 }).user_id

Check "사용자 단건 조회 #1" (Req GET /users/$UID1 $null $TOKEN)
Check "사용자 단건 조회 #2" (Req GET /users/$UID2 $null $TOKEN)
Check "사용자 단건 조회 #3" (Req GET /users/$UID3 $null $TOKEN)
Check "사용자 단건 - 없는 ID #1" (Req GET /users/99991 $null $TOKEN) 31003
Check "사용자 단건 - 없는 ID #2" (Req GET /users/99992 $null $TOKEN) 31003
Check "사용자 단건 - 없는 ID #3" (Req GET /users/99993 $null $TOKEN) 31003
Check "사용자 수정 #1" (Req PATCH /users/$UID1 @{ user_name="수정유저1" } $TOKEN)
Check "사용자 수정 #2" (Req PATCH /users/$UID2 @{ user_name="수정유저2" } $TOKEN)
Check "사용자 수정 #3" (Req PATCH /users/$UID3 @{ user_name="수정유저3" } $TOKEN)
Check "사용자 수정 - 연락처/부서/직급 #1" (Req PATCH /users/$UID1 @{ phone_number="010-9999-0001"; department="개발팀"; position="사원" } $TOKEN)
Check "사용자 수정 - 연락처/부서/직급 #2" (Req PATCH /users/$UID2 @{ phone_number="010-9999-0002"; department="개발팀"; position="사원" } $TOKEN)
Check "사용자 수정 - 연락처/부서/직급 #3" (Req PATCH /users/$UID3 @{ phone_number="010-9999-0003"; department="개발팀"; position="사원" } $TOKEN)
Check "사용자 수정 실패 - 휴대폰번호 길이초과 #1" (Req PATCH /users/$UID1 @{ phone_number=("0" * 21) } $TOKEN) 30002
Check "사용자 수정 실패 - 휴대폰번호 길이초과 #2" (Req PATCH /users/$UID2 @{ phone_number=("0" * 21) } $TOKEN) 30002
Check "사용자 수정 실패 - 휴대폰번호 길이초과 #3" (Req PATCH /users/$UID3 @{ phone_number=("0" * 21) } $TOKEN) 30002

Check "사용자 승인 #1" (Req POST /users/$UID1/approve $null $TOKEN)
Check "사용자 승인 #2" (Req POST /users/$UID2/approve $null $TOKEN)
Check "사용자 반려 #1" (Req POST /users/$UID3/reject $null $TOKEN)
Check "이미 승인된 사용자 재승인 #1" (Req POST /users/$UID1/approve $null $TOKEN) 30003
Check "이미 승인된 사용자 재승인 #2" (Req POST /users/$UID2/approve $null $TOKEN) 30003
Check "이미 승인된 사용자 재승인 #3" (Req POST /users/$UID1/approve $null $TOKEN) 30003

Check "반려 후 로그인 차단 #1" (Req POST /auth/login @{ login_id=$U3; password="test1234!" }) 10006
Check "반려 후 로그인 차단 #2" (Req POST /auth/login @{ login_id=$U3; password="test1234!" }) 10006
Check "반려 후 로그인 차단 #3" (Req POST /auth/login @{ login_id=$U3; password="test1234!" }) 10006

# 반려된 사용자를 승인대기로 되돌리기 (PATCH /users/:id, status=0) - 반려 후 재가입 영구 차단 이슈 대응
$r4 = Check "반려 사용자 승인대기로 복귀 #1" (Req PATCH /users/$UID3 @{ status=0 } $TOKEN)
Check       "반려 사용자 승인대기로 복귀 #2" (Req PATCH /users/$UID3 @{ status=0 } $TOKEN)
Check       "반려 사용자 승인대기로 복귀 #3" (Req PATCH /users/$UID3 @{ status=0 } $TOKEN)
if ($r4.data.status -ne 0) { Write-Host "  [FAIL] 승인대기 복귀 미동작 (actual=$($r4.data.status))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] 승인대기 복귀 확인 (status=0)" -ForegroundColor Green; $script:PASS++ }

Check "승인대기 복귀 후 로그인 차단 #1" (Req POST /auth/login @{ login_id=$U3; password="test1234!" }) 10005
Check "승인대기 복귀 후 로그인 차단 #2" (Req POST /auth/login @{ login_id=$U3; password="test1234!" }) 10005
Check "승인대기 복귀 후 로그인 차단 #3" (Req POST /auth/login @{ login_id=$U3; password="test1234!" }) 10005

Check "승인 후 로그인 #1" (Req POST /auth/login @{ login_id=$U1; password="test1234!" })
Check       "승인 후 로그인 #2" (Req POST /auth/login @{ login_id=$U1; password="test1234!" })
Check       "승인 후 로그인 #3" (Req POST /auth/login @{ login_id=$U1; password="test1234!" })

Check "비밀번호 초기화 #1" (Req POST /users/$UID1/reset-password @{ new_password="reset1234!" } $TOKEN)
Check "비밀번호 초기화 #2" (Req POST /users/$UID2/reset-password @{ new_password="reset1234!" } $TOKEN)
Check "비밀번호 초기화 #3" (Req POST /users/$UID3/reset-password @{ new_password="reset1234!" } $TOKEN)

# DEVELOPER는 본인 소속 회사(company_id=2) 사용자를 status 제한 없이 조회 가능해야 함
$DEV_TOKEN_USER = (Req POST /auth/login @{ login_id="dev"; password="1234" }).data.access_token
1..3 | ForEach-Object {
  $i = $_
  Req POST /auth/signup @{ company_id=2; login_id="devscope${i}_$TS"; password="test1234!"; user_name="DevScope$i"; email="devscope${i}_${TS}@test.com"; phone_number="010-7000-000$i" } | Out-Null
  $devList = Req GET "/users?page=1&page_size=100&status=0" $null $DEV_TOKEN_USER
  $found = $devList.data.items | Where-Object { $_.login_id -eq "devscope${i}_$TS" }
  if ($found) {
    $script:PASS++
    Write-Host "  [PASS] DEVELOPER 승인대기 사용자 목록 조회 #$i" -ForegroundColor Green
  } else {
    $script:FAIL++
    Write-Host "  [FAIL] DEVELOPER 승인대기 사용자 목록 조회 #$i" -ForegroundColor Red
  }
}

# ============================================================
# 7. USER ROLE
# ============================================================
Section "7. USER ROLE"

Check "역할 목록 조회 #1" (Req GET "/user-roles?page=1&page_size=20" $null $TOKEN)
Check "역할 목록 조회 #2" (Req GET "/user-roles?page=1&page_size=20&user_id=$UID1" $null $TOKEN)
Check "역할 목록 조회 #3" (Req GET "/user-roles?page=1&page_size=20&project_id=$PROJID" $null $TOKEN)

Check "역할 부여 #1" (Req POST /user-roles @{ user_id=$UID1; project_id=$PROJID;  role_code=20 } $TOKEN)
Check "역할 부여 #2" (Req POST /user-roles @{ user_id=$UID1; project_id=$PROJID2; role_code=30 } $TOKEN)
Check "역할 부여 #3" (Req POST /user-roles @{ user_id=$UID2; project_id=$PROJID;  role_code=40 } $TOKEN)
Check "역할 부여 실패 - 중복 #1" (Req POST /user-roles @{ user_id=$UID1; project_id=$PROJID;  role_code=20 } $TOKEN) 32001
Check "역할 부여 실패 - 중복 #2" (Req POST /user-roles @{ user_id=$UID1; project_id=$PROJID2; role_code=30 } $TOKEN) 32001
Check "역할 부여 실패 - 중복 #3" (Req POST /user-roles @{ user_id=$UID2; project_id=$PROJID;  role_code=40 } $TOKEN) 32001
Check "역할 수정 #1" (Req PATCH /user-roles/$UID1/$PROJID  @{ role_code=30 } $TOKEN)
Check "역할 수정 #2" (Req PATCH /user-roles/$UID1/$PROJID2 @{ role_code=20 } $TOKEN)
Check "역할 수정 #3" (Req PATCH /user-roles/$UID2/$PROJID  @{ role_code=20 } $TOKEN)

# ============================================================
# 7A. PROJECT-SCOPED ROLE 검증 (교차 프로젝트 권한 차단)
# ============================================================
# UID1은 위 역할 수정으로 PROJID=30(APPROVER), PROJID2=20(DEVELOPER) 보유.
# JWT 전역 role_code는 MIN(30,20)=20(DEVELOPER)이라 라우트 레벨 requireRole만으로는
# PROJID(실제론 APPROVER일 뿐인 프로젝트)에서도 DEVELOPER 쓰기가 통과되어버리는 결함을 검증한다.
Section "7A. PROJECT-SCOPED ROLE 검증"

$ru1 = Req POST /auth/login @{ login_id=$U1; password="reset1234!" }
$TOKEN_U1 = $ru1.data.access_token

$scopeCg = Check "PROJID 코드그룹 생성(SA, 테스트자원) #1" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="SCOPE_CG_$TS"; code_group_name="스코프테스트" } $TOKEN)
$SCOPE_CGID = $scopeCg.data.code_group_id
$scopeApi = Check "PROJID API 생성(SA, 테스트자원) #1" (Req POST /apis @{ project_id=$PROJID; api_code="SCOPE_API_$TS"; api_name="스코프테스트"; endpoint="/v1/scope" } $TOKEN)
$SCOPE_APIID = $scopeApi.data.api_id

Check "교차프로젝트 코드그룹 생성 차단 #1" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="XCG1_$TS"; code_group_name="차단" } $TOKEN_U1) 20001
Check "교차프로젝트 코드그룹 생성 차단 #2" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="XCG2_$TS"; code_group_name="차단" } $TOKEN_U1) 20001
Check "교차프로젝트 코드그룹 생성 차단 #3" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="XCG3_$TS"; code_group_name="차단" } $TOKEN_U1) 20001
Check "교차프로젝트 코드그룹 수정 차단 #1" (Req PATCH /code-groups/$SCOPE_CGID @{ code_group_name="변조시도1" } $TOKEN_U1) 20001
Check "교차프로젝트 코드그룹 수정 차단 #2" (Req PATCH /code-groups/$SCOPE_CGID @{ code_group_name="변조시도2" } $TOKEN_U1) 20001
Check "교차프로젝트 코드그룹 수정 차단 #3" (Req PATCH /code-groups/$SCOPE_CGID @{ code_group_name="변조시도3" } $TOKEN_U1) 20001

Check "교차프로젝트 API 생성 차단 #1" (Req POST /apis @{ project_id=$PROJID; api_code="XA1_$TS"; api_name="차단"; endpoint="/v1/x1" } $TOKEN_U1) 20001
Check "교차프로젝트 API 생성 차단 #2" (Req POST /apis @{ project_id=$PROJID; api_code="XA2_$TS"; api_name="차단"; endpoint="/v1/x2" } $TOKEN_U1) 20001
Check "교차프로젝트 API 생성 차단 #3" (Req POST /apis @{ project_id=$PROJID; api_code="XA3_$TS"; api_name="차단"; endpoint="/v1/x3" } $TOKEN_U1) 20001
Check "교차프로젝트 API 수정 차단 #1" (Req PATCH /apis/$SCOPE_APIID @{ api_name="변조시도1" } $TOKEN_U1) 20001
Check "교차프로젝트 API 수정 차단 #2" (Req PATCH /apis/$SCOPE_APIID @{ api_name="변조시도2" } $TOKEN_U1) 20001
Check "교차프로젝트 API 수정 차단 #3" (Req PATCH /apis/$SCOPE_APIID @{ api_name="변조시도3" } $TOKEN_U1) 20001

$scopeItem = Check "교차프로젝트 코드아이템 생성 차단용 자원(SA) #1" (Req POST /code-items @{ code_group_id=$SCOPE_CGID; code_value="A"; code_name="A"; display_order=1 } $TOKEN)
$SCOPE_ITEMID = $scopeItem.data.code_item_id
Check "교차프로젝트 코드아이템 생성 차단 #1" (Req POST /code-items @{ code_group_id=$SCOPE_CGID; code_value="X1"; code_name="차단"; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 코드아이템 생성 차단 #2" (Req POST /code-items @{ code_group_id=$SCOPE_CGID; code_value="X2"; code_name="차단"; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 코드아이템 생성 차단 #3" (Req POST /code-items @{ code_group_id=$SCOPE_CGID; code_value="X3"; code_name="차단"; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 코드아이템 수정 차단 #1" (Req PATCH /code-items/$SCOPE_ITEMID @{ code_name="변조시도1" } $TOKEN_U1) 20001
Check "교차프로젝트 코드아이템 수정 차단 #2" (Req PATCH /code-items/$SCOPE_ITEMID @{ code_name="변조시도2" } $TOKEN_U1) 20001
Check "교차프로젝트 코드아이템 수정 차단 #3" (Req PATCH /code-items/$SCOPE_ITEMID @{ code_name="변조시도3" } $TOKEN_U1) 20001

$scopeReq = Check "교차프로젝트 Request파라미터 생성 차단용 자원(SA) #1" (Req POST /apis/$SCOPE_APIID/requests @{ parameter_name="p1"; parameter_label="P1"; parameter_type=1; component_type=1; is_required=1; display_order=1 } $TOKEN)
$SCOPE_REQID = $scopeReq.data.api_request_id
Check "교차프로젝트 Request파라미터 생성 차단 #1" (Req POST /apis/$SCOPE_APIID/requests @{ parameter_name="x1"; parameter_label="X1"; parameter_type=1; component_type=1; is_required=1; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 Request파라미터 생성 차단 #2" (Req POST /apis/$SCOPE_APIID/requests @{ parameter_name="x2"; parameter_label="X2"; parameter_type=1; component_type=1; is_required=1; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 Request파라미터 생성 차단 #3" (Req POST /apis/$SCOPE_APIID/requests @{ parameter_name="x3"; parameter_label="X3"; parameter_type=1; component_type=1; is_required=1; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 Request파라미터 수정 차단 #1" (Req PATCH /api-requests/$SCOPE_REQID @{ parameter_label="변조시도1" } $TOKEN_U1) 20001
Check "교차프로젝트 Request파라미터 수정 차단 #2" (Req PATCH /api-requests/$SCOPE_REQID @{ parameter_label="변조시도2" } $TOKEN_U1) 20001
Check "교차프로젝트 Request파라미터 수정 차단 #3" (Req PATCH /api-requests/$SCOPE_REQID @{ parameter_label="변조시도3" } $TOKEN_U1) 20001

$scopeRes = Check "교차프로젝트 Response파라미터 생성 차단용 자원(SA) #1" (Req POST /apis/$SCOPE_APIID/responses @{ parameter_name="r1"; parameter_label="R1"; parameter_type=1; display_order=1 } $TOKEN)
$SCOPE_RESID = $scopeRes.data.api_response_id
Check "교차프로젝트 Response파라미터 생성 차단 #1" (Req POST /apis/$SCOPE_APIID/responses @{ parameter_name="y1"; parameter_label="Y1"; parameter_type=1; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 Response파라미터 생성 차단 #2" (Req POST /apis/$SCOPE_APIID/responses @{ parameter_name="y2"; parameter_label="Y2"; parameter_type=1; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 Response파라미터 생성 차단 #3" (Req POST /apis/$SCOPE_APIID/responses @{ parameter_name="y3"; parameter_label="Y3"; parameter_type=1; display_order=1 } $TOKEN_U1) 20001
Check "교차프로젝트 Response파라미터 수정 차단 #1" (Req PATCH /api-responses/$SCOPE_RESID @{ parameter_label="변조시도1" } $TOKEN_U1) 20001
Check "교차프로젝트 Response파라미터 수정 차단 #2" (Req PATCH /api-responses/$SCOPE_RESID @{ parameter_label="변조시도2" } $TOKEN_U1) 20001
Check "교차프로젝트 Response파라미터 수정 차단 #3" (Req PATCH /api-responses/$SCOPE_RESID @{ parameter_label="변조시도3" } $TOKEN_U1) 20001

# UID1은 PROJID2에서 실제 DEVELOPER(20)이므로 정상 동작해야 함
$okCg = Check "본인프로젝트 코드그룹 생성 정상동작 #1" (Req POST /code-groups @{ project_id=$PROJID2; code_group_code="OK_CG1_$TS"; code_group_name="정상" } $TOKEN_U1)
Check "본인프로젝트 코드그룹 생성 정상동작 #2" (Req POST /code-groups @{ project_id=$PROJID2; code_group_code="OK_CG2_$TS"; code_group_name="정상" } $TOKEN_U1)
Check "본인프로젝트 코드그룹 생성 정상동작 #3" (Req POST /code-groups @{ project_id=$PROJID2; code_group_code="OK_CG3_$TS"; code_group_name="정상" } $TOKEN_U1)
$OK_CGID = $okCg.data.code_group_id
Check "본인프로젝트 코드그룹 수정 정상동작 #1" (Req PATCH /code-groups/$OK_CGID @{ code_group_name="정상수정1" } $TOKEN_U1)
Check "본인프로젝트 코드그룹 수정 정상동작 #2" (Req PATCH /code-groups/$OK_CGID @{ code_group_name="정상수정2" } $TOKEN_U1)
Check "본인프로젝트 코드그룹 수정 정상동작 #3" (Req PATCH /code-groups/$OK_CGID @{ code_group_name="정상수정3" } $TOKEN_U1)

$okApi = Check "본인프로젝트 API 생성 정상동작 #1" (Req POST /apis @{ project_id=$PROJID2; api_code="OK_API1_$TS"; api_name="정상"; endpoint="/v1/ok1" } $TOKEN_U1)
Check "본인프로젝트 API 생성 정상동작 #2" (Req POST /apis @{ project_id=$PROJID2; api_code="OK_API2_$TS"; api_name="정상"; endpoint="/v1/ok2" } $TOKEN_U1)
Check "본인프로젝트 API 생성 정상동작 #3" (Req POST /apis @{ project_id=$PROJID2; api_code="OK_API3_$TS"; api_name="정상"; endpoint="/v1/ok3" } $TOKEN_U1)
$OK_APIID = $okApi.data.api_id
Check "본인프로젝트 API 수정 정상동작 #1" (Req PATCH /apis/$OK_APIID @{ api_name="정상수정1" } $TOKEN_U1)
Check "본인프로젝트 API 수정 정상동작 #2" (Req PATCH /apis/$OK_APIID @{ api_name="정상수정2" } $TOKEN_U1)
Check "본인프로젝트 API 수정 정상동작 #3" (Req PATCH /apis/$OK_APIID @{ api_name="정상수정3" } $TOKEN_U1)

# SUPER_ADMIN은 어느 프로젝트에도 user_role 배정 없이 항상 통과해야 함
Check "SUPER_ADMIN 임의 프로젝트 코드그룹 생성 #1" (Req POST /code-groups @{ project_id=$PROJID;  code_group_code="SA_CG1_$TS"; code_group_name="SA정상" } $TOKEN)
Check "SUPER_ADMIN 임의 프로젝트 코드그룹 생성 #2" (Req POST /code-groups @{ project_id=$PROJID2; code_group_code="SA_CG2_$TS"; code_group_name="SA정상" } $TOKEN)
Check "SUPER_ADMIN 임의 프로젝트 코드그룹 생성 #3" (Req POST /code-groups @{ project_id=$PROJID;  code_group_code="SA_CG3_$TS"; code_group_name="SA정상" } $TOKEN)

# ============================================================
# 7B. 프로젝트 조회 스코핑 (company 소속이 아닌 user_role 기준)
# ============================================================
# UID2는 PROJID에만 role(20=DEVELOPER)이 있고 PROJID2에는 role이 없음 — 같은 회사($CID) 소속이어도
# user_role이 없는 프로젝트는 조회에서 제외되어야 한다 (기존엔 company 소속 전체가 보였음).
# GET /projects, GET /projects/:project_id는 SUPER_ADMIN/DEVELOPER 전용 라우트라 DEVELOPER로 검증(APPROVER/OPERATOR는 403).
Section "7B. 프로젝트 조회 스코핑"

$ru2 = Req POST /auth/login @{ login_id=$U2; password="reset1234!" }
$TOKEN_U2 = $ru2.data.access_token

Check "role 있는 프로젝트 단건조회 #1" (Req GET /projects/$PROJID $null $TOKEN_U2)
Check "role 있는 프로젝트 단건조회 #2" (Req GET /projects/$PROJID $null $TOKEN_U2)
Check "role 있는 프로젝트 단건조회 #3" (Req GET /projects/$PROJID $null $TOKEN_U2)
Check "role 없는 프로젝트 단건조회 차단 #1" (Req GET /projects/$PROJID2 $null $TOKEN_U2) 31002
Check "role 없는 프로젝트 단건조회 차단 #2" (Req GET /projects/$PROJID2 $null $TOKEN_U2) 31002
Check "role 없는 프로젝트 단건조회 차단 #3" (Req GET /projects/$PROJID2 $null $TOKEN_U2) 31002

# U1은 PROJID=30(APPROVER), PROJID2=20(DEVELOPER) 보유 — role은 있지만 DEVELOPER가 아닌 프로젝트도
# 관리 화면(/admin/projects) 단건·목록 조회에서 차단되어야 한다(기존엔 role만 있으면 통과).
Check "DEVELOPER 아닌 역할 프로젝트 단건조회 차단 #1" (Req GET /projects/$PROJID $null $TOKEN_U1) 31002
Check "DEVELOPER 아닌 역할 프로젝트 단건조회 차단 #2" (Req GET /projects/$PROJID $null $TOKEN_U1) 31002
Check "DEVELOPER 아닌 역할 프로젝트 단건조회 차단 #3" (Req GET /projects/$PROJID $null $TOKEN_U1) 31002
Check "실제 DEVELOPER 프로젝트 단건조회 정상 #1" (Req GET /projects/$PROJID2 $null $TOKEN_U1)
Check "실제 DEVELOPER 프로젝트 단건조회 정상 #2" (Req GET /projects/$PROJID2 $null $TOKEN_U1)
Check "실제 DEVELOPER 프로젝트 단건조회 정상 #3" (Req GET /projects/$PROJID2 $null $TOKEN_U1)

$projListU1 = Req GET "/projects?page=1&page_size=20" $null $TOKEN_U1
if ($projListU1.data.items.project_id -contains $PROJID) { Write-Host "  [FAIL] DEVELOPER 아닌 역할 프로젝트가 목록에 노출됨 (PROJID=$PROJID)" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] DEVELOPER 아닌 역할 프로젝트 목록조회 제외 확인" -ForegroundColor Green; $script:PASS++ }
if ($projListU1.data.items.project_id -contains $PROJID2) { Write-Host "  [PASS] 실제 DEVELOPER 프로젝트 목록조회 포함 확인" -ForegroundColor Green; $script:PASS++ } else { Write-Host "  [FAIL] 실제 DEVELOPER 프로젝트가 목록에서 누락됨 (PROJID2=$PROJID2)" -ForegroundColor Red; $script:FAIL++ }

# ============================================================
# 7B2. 프로젝트 연결정보 수정 (api_base_url, DEVELOPER 자체 관리)
# ============================================================
# UID2는 PROJID에만 DEVELOPER(20) role이 있음 — PROJID(본인 프로젝트)는 수정 성공, PROJID2(무관 프로젝트)는 20001 차단.
# SUPER_ADMIN은 어느 프로젝트든 항상 통과.
Section "7B2. 프로젝트 연결정보 수정"

Check "연결정보 수정 SA #1" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://conn1.test.com" } $TOKEN)
Check "연결정보 수정 SA #2" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://conn2.test.com" } $TOKEN)
Check "연결정보 수정 SA #3" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://conn3.test.com" } $TOKEN)
Check "연결정보 수정 DEVELOPER 본인프로젝트 #1" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://dev-conn1.test.com" } $TOKEN_U2)
Check "연결정보 수정 DEVELOPER 본인프로젝트 #2" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://dev-conn2.test.com" } $TOKEN_U2)
Check "연결정보 수정 DEVELOPER 본인프로젝트 #3" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://dev-conn3.test.com" } $TOKEN_U2)
Check "연결정보 수정 DEVELOPER 무관프로젝트 차단 #1" (Req PATCH "/projects/$PROJID2/connection" @{ api_base_url="http://dev-conn.test.com" } $TOKEN_U2) 20001
Check "연결정보 수정 DEVELOPER 무관프로젝트 차단 #2" (Req PATCH "/projects/$PROJID2/connection" @{ api_base_url="http://dev-conn.test.com" } $TOKEN_U2) 20001
Check "연결정보 수정 DEVELOPER 무관프로젝트 차단 #3" (Req PATCH "/projects/$PROJID2/connection" @{ api_base_url="http://dev-conn.test.com" } $TOKEN_U2) 20001
Check "연결정보 수정 실패 - 필수값 누락 #1" (Req PATCH "/projects/$PROJID/connection" @{} $TOKEN) 30001
Check "연결정보 수정 실패 - 필수값 누락 #2" (Req PATCH "/projects/$PROJID/connection" @{} $TOKEN) 30001
Check "연결정보 수정 실패 - 필수값 누락 #3" (Req PATCH "/projects/$PROJID/connection" @{} $TOKEN) 30001
Check "연결정보 수정 실패 - URL 길이초과 #1" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url=("http://x.com/" + ("a" * 256)) } $TOKEN) 30002
Check "연결정보 수정 실패 - URL 길이초과 #2" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url=("http://x.com/" + ("a" * 256)) } $TOKEN) 30002
Check "연결정보 수정 실패 - URL 길이초과 #3" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url=("http://x.com/" + ("a" * 256)) } $TOKEN) 30002
# 원복 (이후 섹션에서 PROJID/PROJID2의 api_base_url을 그대로 참조하는 케이스가 없어 필수는 아니지만, 상태를 깔끔하게 유지)
Check "연결정보 원복 #1" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://api1.test.com" } $TOKEN)

# ============================================================
# 7B3. 프로젝트 X-API-Key 발급/재발급
# ============================================================
# UID2는 PROJID에만 DEVELOPER(20) role이 있음 — PROJID(본인 프로젝트)는 발급 성공, PROJID2(무관 프로젝트)는 20001 차단.
# 발급 응답에만 평문 api_key가 실리고, 이후 GET에서는 has_api_key만 노출됨과 api_base_url 변경 시 자동폐기까지 함께 검증.
Section "7B3. 프로젝트 X-API-Key 발급"

$ik1 = Check "API 키 발급 SA #1" (Req POST "/projects/$PROJID/api-key" @{} $TOKEN)
Check "API 키 발급 SA #2" (Req POST "/projects/$PROJID/api-key" @{} $TOKEN)
Check "API 키 발급 SA #3" (Req POST "/projects/$PROJID/api-key" @{} $TOKEN)
if ($ik1.data.has_api_key -ne 1 -or -not $ik1.data.api_key -or $ik1.data.api_key.Length -ne 64) { Write-Host "  [FAIL] 발급 응답 형식 불일치 (has_api_key=$($ik1.data.has_api_key), api_key_len=$($ik1.data.api_key.Length))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] 발급 응답 형식 확인 (has_api_key=1, api_key 64자 hex)" -ForegroundColor Green; $script:PASS++ }

Check "API 키 발급 DEVELOPER 본인프로젝트 #1" (Req POST "/projects/$PROJID/api-key" @{} $TOKEN_U2)
Check "API 키 발급 DEVELOPER 본인프로젝트 #2" (Req POST "/projects/$PROJID/api-key" @{} $TOKEN_U2)
Check "API 키 발급 DEVELOPER 본인프로젝트 #3" (Req POST "/projects/$PROJID/api-key" @{} $TOKEN_U2)
Check "API 키 발급 DEVELOPER 무관프로젝트 차단 #1" (Req POST "/projects/$PROJID2/api-key" @{} $TOKEN_U2) 20001
Check "API 키 발급 DEVELOPER 무관프로젝트 차단 #2" (Req POST "/projects/$PROJID2/api-key" @{} $TOKEN_U2) 20001
Check "API 키 발급 DEVELOPER 무관프로젝트 차단 #3" (Req POST "/projects/$PROJID2/api-key" @{} $TOKEN_U2) 20001

# GET 응답에는 has_api_key만 노출되고 api_key(평문/암호문 어느 쪽도)는 절대 포함되지 않아야 함
$gp1 = Req GET /projects/$PROJID $null $TOKEN
if ($gp1.data.has_api_key -ne 1 -or $null -ne $gp1.data.api_key) { Write-Host "  [FAIL] GET 프로젝트 api_key 비노출 위반 (has_api_key=$($gp1.data.has_api_key), api_key=$($gp1.data.api_key))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] GET 프로젝트는 has_api_key만 노출, api_key 미포함 확인" -ForegroundColor Green; $script:PASS++ }

# api_base_url 변경 시 api_key 자동 폐기 확인
Check "연결정보 변경으로 API 키 자동폐기 트리거" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://key-revoke-test.com" } $TOKEN)
$gp2 = Req GET /projects/$PROJID $null $TOKEN
if ($gp2.data.has_api_key -ne 0) { Write-Host "  [FAIL] api_base_url 변경 후 api_key 자동폐기 미동작 (has_api_key=$($gp2.data.has_api_key))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] api_base_url 변경 시 api_key 자동폐기 확인 (has_api_key=0)" -ForegroundColor Green; $script:PASS++ }

# 원복
Check "연결정보 원복 #2" (Req PATCH "/projects/$PROJID/connection" @{ api_base_url="http://api1.test.com" } $TOKEN)

# ============================================================
# 7C. 회사 조회 스코핑 (APPROVER/OPERATOR 허용)
# ============================================================
Section "7C. 회사 조회 스코핑"

$rdev = Req POST /auth/login @{ login_id="dev"; password="1234" }
$rapv = Req POST /auth/login @{ login_id="apv"; password="1234" }
$rop  = Req POST /auth/login @{ login_id="op";  password="1234" }
$TOKEN_DEV0 = $rdev.data.access_token
$TOKEN_APV0 = $rapv.data.access_token
$TOKEN_OP0  = $rop.data.access_token

Check "회사 목록 조회 - DEV #1" (Req GET "/companies?page=1&page_size=20" $null $TOKEN_DEV0)
Check "회사 목록 조회 - APV #1" (Req GET "/companies?page=1&page_size=20" $null $TOKEN_APV0)
Check "회사 목록 조회 - OP  #1" (Req GET "/companies?page=1&page_size=20" $null $TOKEN_OP0)

Check "회사 단건 조회 - APV(본인회사) #1" (Req GET /companies/2 $null $TOKEN_APV0)
Check "회사 단건 조회 - APV(본인회사) #2" (Req GET /companies/2 $null $TOKEN_APV0)
Check "회사 단건 조회 - APV(본인회사) #3" (Req GET /companies/2 $null $TOKEN_APV0)
Check "회사 단건 조회 - OP(본인회사) #1" (Req GET /companies/2 $null $TOKEN_OP0)
Check "회사 단건 조회 - OP(본인회사) #2" (Req GET /companies/2 $null $TOKEN_OP0)
Check "회사 단건 조회 - OP(본인회사) #3" (Req GET /companies/2 $null $TOKEN_OP0)
Check "회사 단건 조회 - APV(타사 차단) #1" (Req GET /companies/1 $null $TOKEN_APV0) 31001
Check "회사 단건 조회 - APV(타사 차단) #2" (Req GET /companies/1 $null $TOKEN_APV0) 31001
Check "회사 단건 조회 - APV(타사 차단) #3" (Req GET /companies/1 $null $TOKEN_APV0) 31001
Check "회사 단건 조회 - OP(타사 차단) #1" (Req GET /companies/1 $null $TOKEN_OP0) 31001
Check "회사 단건 조회 - OP(타사 차단) #2" (Req GET /companies/1 $null $TOKEN_OP0) 31001
Check "회사 단건 조회 - OP(타사 차단) #3" (Req GET /companies/1 $null $TOKEN_OP0) 31001

# ============================================================
# 7D. 내 role_code 조회 (GET /user-roles/me)
# ============================================================
Section "7D. 내 role_code 조회"

$myRoleSA  = Check "내 역할 조회 - SA(배정 없어도 10) #1" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN)
Check "내 역할 조회 - SA(배정 없어도 10) #2" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN)
Check "내 역할 조회 - SA(배정 없어도 10) #3" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN)
if ($myRoleSA.data.role_code -ne 10) { $script:FAIL++; Write-Host "  [FAIL] SA role_code 값 불일치 (expected 10, got $($myRoleSA.data.role_code))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] SA role_code 값 확인" -ForegroundColor Green }

$myRoleU1 = Check "내 역할 조회 - role 있음(U1/PROJID2=20) #1" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN_U1)
Check "내 역할 조회 - role 있음(U1/PROJID2=20) #2" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN_U1)
Check "내 역할 조회 - role 있음(U1/PROJID2=20) #3" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN_U1)
if ($myRoleU1.data.role_code -ne 20) { $script:FAIL++; Write-Host "  [FAIL] U1 role_code 값 불일치 (expected 20, got $($myRoleU1.data.role_code))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] U1 role_code 값 확인" -ForegroundColor Green }

$myRoleU2 = Check "내 역할 조회 - role 없음(U2/PROJID2=null) #1" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN_U2)
Check "내 역할 조회 - role 없음(U2/PROJID2=null) #2" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN_U2)
Check "내 역할 조회 - role 없음(U2/PROJID2=null) #3" (Req GET "/user-roles/me?project_id=$PROJID2" $null $TOKEN_U2)
if ($null -ne $myRoleU2.data.role_code) { $script:FAIL++; Write-Host "  [FAIL] U2 role_code 값 불일치 (expected null, got $($myRoleU2.data.role_code))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] U2 role_code null 확인" -ForegroundColor Green }

Check "내 역할 조회 실패 - project_id 누락 #1" (Req GET "/user-roles/me" $null $TOKEN_U1) 30001
Check "내 역할 조회 실패 - project_id 누락 #2" (Req GET "/user-roles/me" $null $TOKEN_U1) 30001
Check "내 역할 조회 실패 - project_id 누락 #3" (Req GET "/user-roles/me" $null $TOKEN_U1) 30001

# ============================================================
# 7E. API/코드그룹/코드아이템 조회(단건·목록) 프로젝트 스코핑 검증
# ============================================================
# GET 계열(SP_GET_API, SP_GET_API_REQUEST/RESPONSE, SP_GET_CODE_GROUP/ITEM,
# SP_GET_CODE_GROUP_LIST/ITEM_LIST, SP_GET_ACTIVE_CODE_ITEMS, SP_GET_ACTIVE_CODE_GROUPS_WITH_ITEMS)는
# 원래 project_id/role 검증이 전혀 없어 ID만 알면 다른 프로젝트 자원도 조회 가능했던 결함을 검증한다.
# U4는 PROJID2에만 실제 DEVELOPER(20) role이 있고 PROJID에는 role이 전혀 없음.
Section "7E. 조회 스코핑 검증 (API/코드그룹/코드아이템)"

$U4 = "tu4_$TS"
Check "회원가입 - U4" (Req POST /auth/signup @{ company_id=$CID; login_id=$U4; password="test1234!"; user_name="TestUser4"; email="t4_${TS}@test.com"; phone_number="010-0000-0004" })
$u4l  = Req GET "/users?page=1&page_size=100" $null $TOKEN
$UID4 = ($u4l.data.items | Where-Object { $_.login_id -eq $U4 }).user_id
Check "사용자 승인 - U4" (Req POST /users/$UID4/approve $null $TOKEN)
Check "역할 부여 - U4@PROJID2 DEVELOPER" (Req POST /user-roles @{ user_id=$UID4; project_id=$PROJID2; role_code=20 } $TOKEN)
$TOKEN_U4 = (Req POST /auth/login @{ login_id=$U4; password="test1234!" }).data.access_token

# --- 단건 조회: PROJID(role 없음) 차단, PROJID2(본인) 정상 ---
Check "교차프로젝트 API 단건조회 차단 #1" (Req GET /apis/$SCOPE_APIID $null $TOKEN_U4) 31006
Check "교차프로젝트 API 단건조회 차단 #2" (Req GET /apis/$SCOPE_APIID $null $TOKEN_U4) 31006
Check "교차프로젝트 API 단건조회 차단 #3" (Req GET /apis/$SCOPE_APIID $null $TOKEN_U4) 31006
Check "본인프로젝트 API 단건조회 정상 #1" (Req GET /apis/$OK_APIID $null $TOKEN_U4)
Check "본인프로젝트 API 단건조회 정상 #2" (Req GET /apis/$OK_APIID $null $TOKEN_U4)
Check "본인프로젝트 API 단건조회 정상 #3" (Req GET /apis/$OK_APIID $null $TOKEN_U4)

Check "교차프로젝트 코드그룹 단건조회 차단 #1" (Req GET /code-groups/$SCOPE_CGID $null $TOKEN_U4) 31004
Check "교차프로젝트 코드그룹 단건조회 차단 #2" (Req GET /code-groups/$SCOPE_CGID $null $TOKEN_U4) 31004
Check "교차프로젝트 코드그룹 단건조회 차단 #3" (Req GET /code-groups/$SCOPE_CGID $null $TOKEN_U4) 31004
Check "본인프로젝트 코드그룹 단건조회 정상 #1" (Req GET /code-groups/$OK_CGID $null $TOKEN_U4)
Check "본인프로젝트 코드그룹 단건조회 정상 #2" (Req GET /code-groups/$OK_CGID $null $TOKEN_U4)
Check "본인프로젝트 코드그룹 단건조회 정상 #3" (Req GET /code-groups/$OK_CGID $null $TOKEN_U4)

Check "교차프로젝트 코드아이템 단건조회 차단 #1" (Req GET /code-items/$SCOPE_ITEMID $null $TOKEN_U4) 31005
Check "교차프로젝트 코드아이템 단건조회 차단 #2" (Req GET /code-items/$SCOPE_ITEMID $null $TOKEN_U4) 31005
Check "교차프로젝트 코드아이템 단건조회 차단 #3" (Req GET /code-items/$SCOPE_ITEMID $null $TOKEN_U4) 31005

Check "교차프로젝트 Request파라미터 단건조회 차단 #1" (Req GET /api-requests/$SCOPE_REQID $null $TOKEN_U4) 31007
Check "교차프로젝트 Request파라미터 단건조회 차단 #2" (Req GET /api-requests/$SCOPE_REQID $null $TOKEN_U4) 31007
Check "교차프로젝트 Request파라미터 단건조회 차단 #3" (Req GET /api-requests/$SCOPE_REQID $null $TOKEN_U4) 31007

Check "교차프로젝트 Response파라미터 단건조회 차단 #1" (Req GET /api-responses/$SCOPE_RESID $null $TOKEN_U4) 31008
Check "교차프로젝트 Response파라미터 단건조회 차단 #2" (Req GET /api-responses/$SCOPE_RESID $null $TOKEN_U4) 31008
Check "교차프로젝트 Response파라미터 단건조회 차단 #3" (Req GET /api-responses/$SCOPE_RESID $null $TOKEN_U4) 31008

# --- 목록 조회: role 없는 프로젝트는 이제 빈 목록이 아니라 20001 에러로 통일됨 ---
Check "코드그룹 목록 교차프로젝트 차단 #1" (Req GET "/code-groups?project_id=$PROJID" $null $TOKEN_U4) 20001
Check "코드그룹 목록 교차프로젝트 차단 #2" (Req GET "/code-groups?project_id=$PROJID" $null $TOKEN_U4) 20001
Check "코드그룹 목록 교차프로젝트 차단 #3" (Req GET "/code-groups?project_id=$PROJID" $null $TOKEN_U4) 20001

$cgListOk = Req GET "/code-groups?project_id=$PROJID2" $null $TOKEN_U4
if (-not ($cgListOk.data.items | Where-Object { $_.code_group_id -eq $OK_CGID })) { $script:FAIL++; Write-Host "  [FAIL] 코드그룹 목록 본인프로젝트 조회 실패" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] 코드그룹 목록 본인프로젝트 조회 확인" -ForegroundColor Green }

Check "코드아이템 목록 교차프로젝트 차단 #1" (Req GET "/code-items?code_group_id=$SCOPE_CGID" $null $TOKEN_U4) 20001
Check "코드아이템 목록 교차프로젝트 차단 #2" (Req GET "/code-items?code_group_id=$SCOPE_CGID" $null $TOKEN_U4) 20001
Check "코드아이템 목록 교차프로젝트 차단 #3" (Req GET "/code-items?code_group_id=$SCOPE_CGID" $null $TOKEN_U4) 20001

Check "활성 코드아이템 교차프로젝트 차단 #1" (Req GET "/code-groups/$SCOPE_CGID/active-items" $null $TOKEN_U4) 20001
Check "활성 코드아이템 교차프로젝트 차단 #2" (Req GET "/code-groups/$SCOPE_CGID/active-items" $null $TOKEN_U4) 20001
Check "활성 코드아이템 교차프로젝트 차단 #3" (Req GET "/code-groups/$SCOPE_CGID/active-items" $null $TOKEN_U4) 20001

Check "활성 코드그룹+아이템 일괄조회 교차프로젝트 차단 #1" (Req GET "/code-groups/active-with-items?project_id=$PROJID" $null $TOKEN_U4) 20001
Check "활성 코드그룹+아이템 일괄조회 교차프로젝트 차단 #2" (Req GET "/code-groups/active-with-items?project_id=$PROJID" $null $TOKEN_U4) 20001
Check "활성 코드그룹+아이템 일괄조회 교차프로젝트 차단 #3" (Req GET "/code-groups/active-with-items?project_id=$PROJID" $null $TOKEN_U4) 20001

$withItemsOk = Req GET "/code-groups/active-with-items?project_id=$PROJID2" $null $TOKEN_U4
if (-not ($withItemsOk.data.items | Where-Object { $_.code_group_id -eq $OK_CGID })) { $script:FAIL++; Write-Host "  [FAIL] 활성 코드그룹+아이템 일괄조회 본인프로젝트 확인 실패" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] 활성 코드그룹+아이템 일괄조회 본인프로젝트 확인" -ForegroundColor Green }

# SUPER_ADMIN은 어느 프로젝트든 role 배정과 무관하게 항상 조회 가능해야 함
Check "SUPER_ADMIN 임의 API 단건조회 #1" (Req GET /apis/$SCOPE_APIID $null $TOKEN)
Check "SUPER_ADMIN 임의 API 단건조회 #2" (Req GET /apis/$SCOPE_APIID $null $TOKEN)
Check "SUPER_ADMIN 임의 API 단건조회 #3" (Req GET /apis/$SCOPE_APIID $null $TOKEN)
Check "SUPER_ADMIN 임의 코드그룹 단건조회 #1" (Req GET /code-groups/$SCOPE_CGID $null $TOKEN)
Check "SUPER_ADMIN 임의 코드그룹 단건조회 #2" (Req GET /code-groups/$SCOPE_CGID $null $TOKEN)
Check "SUPER_ADMIN 임의 코드그룹 단건조회 #3" (Req GET /code-groups/$SCOPE_CGID $null $TOKEN)

# ============================================================
# 8. CODE GROUP
# ============================================================
Section "8. CODE GROUP"

$cg1 = Check "코드그룹 생성 #1" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="STATUS"; code_group_name="상태코드"; description="상태 코드 그룹" } $TOKEN)
Check "코드그룹 생성 #2" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="TYPE";   code_group_name="타입코드" } $TOKEN)
Check "코드그룹 생성 #3" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="GRADE";  code_group_name="등급코드" } $TOKEN)
Check "코드그룹 생성 실패 - 중복코드 #1" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="STATUS"; code_group_name="중복" } $TOKEN) 32001
Check "코드그룹 생성 실패 - 중복코드 #2" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="TYPE";   code_group_name="중복" } $TOKEN) 32001
Check "코드그룹 생성 실패 - 중복코드 #3" (Req POST /code-groups @{ project_id=$PROJID; code_group_code="GRADE";  code_group_name="중복" } $TOKEN) 32001

$CGID = $cg1.data.code_group_id

Check "코드그룹 목록 조회 #1" (Req GET "/code-groups?project_id=$PROJID" $null $TOKEN)
Check "코드그룹 목록 조회 #2" (Req GET "/code-groups?project_id=$PROJID&status=1" $null $TOKEN)
Check "코드그룹 목록 조회 #3" (Req GET "/code-groups?project_id=$PROJID" $null $TOKEN)
Check "코드그룹 단건 조회 #1" (Req GET /code-groups/$CGID $null $TOKEN)
Check "코드그룹 단건 조회 #2" (Req GET /code-groups/$CGID $null $TOKEN)
Check "코드그룹 단건 조회 #3" (Req GET /code-groups/$CGID $null $TOKEN)
Check "코드그룹 단건 - 없는 ID #1" (Req GET /code-groups/99991 $null $TOKEN) 31004
Check "코드그룹 단건 - 없는 ID #2" (Req GET /code-groups/99992 $null $TOKEN) 31004
Check "코드그룹 단건 - 없는 ID #3" (Req GET /code-groups/99993 $null $TOKEN) 31004
Check "코드그룹 수정 #1" (Req PATCH /code-groups/$CGID @{ code_group_name="상태코드(수정)" } $TOKEN)
Check "코드그룹 수정 #2" (Req PATCH /code-groups/$CGID @{ description="수정설명" } $TOKEN)
Check "코드그룹 수정 #3" (Req PATCH /code-groups/$CGID @{ code_group_name="STATUS그룹" } $TOKEN)

# ============================================================
# 9. CODE ITEM
# ============================================================
Section "9. CODE ITEM"

$ci1 = Check "코드아이템 생성 #1" (Req POST /code-items @{ code_group_id=$CGID; code_value="ACTIVE";   code_name="활성";   display_order=10 } $TOKEN)
Check "코드아이템 생성 #2" (Req POST /code-items @{ code_group_id=$CGID; code_value="INACTIVE"; code_name="비활성"; display_order=20 } $TOKEN)
Check "코드아이템 생성 #3" (Req POST /code-items @{ code_group_id=$CGID; code_value="DELETED";  code_name="삭제됨"; display_order=30 } $TOKEN)
Check "코드아이템 생성 실패 - 중복값 #1" (Req POST /code-items @{ code_group_id=$CGID; code_value="ACTIVE";   code_name="중복"; display_order=99 } $TOKEN) 32001
Check "코드아이템 생성 실패 - 중복값 #2" (Req POST /code-items @{ code_group_id=$CGID; code_value="INACTIVE"; code_name="중복"; display_order=99 } $TOKEN) 32001
Check "코드아이템 생성 실패 - 중복값 #3" (Req POST /code-items @{ code_group_id=$CGID; code_value="DELETED";  code_name="중복"; display_order=99 } $TOKEN) 32001

$CIID = $ci1.data.code_item_id

Check "코드아이템 목록 조회 #1" (Req GET "/code-items?code_group_id=$CGID" $null $TOKEN)
Check "코드아이템 목록 조회 #2" (Req GET "/code-items?code_group_id=$CGID&status=1" $null $TOKEN)
Check "코드아이템 목록 조회 #3" (Req GET "/code-items?code_group_id=$CGID" $null $TOKEN)
Check "코드아이템 단건 조회 #1" (Req GET /code-items/$CIID $null $TOKEN)
Check "코드아이템 단건 조회 #2" (Req GET /code-items/$CIID $null $TOKEN)
Check "코드아이템 단건 조회 #3" (Req GET /code-items/$CIID $null $TOKEN)
Check "코드아이템 단건 - 없는 ID #1" (Req GET /code-items/99991 $null $TOKEN) 31005
Check "코드아이템 단건 - 없는 ID #2" (Req GET /code-items/99992 $null $TOKEN) 31005
Check "코드아이템 단건 - 없는 ID #3" (Req GET /code-items/99993 $null $TOKEN) 31005
Check "코드아이템 수정 #1" (Req PATCH /code-items/$CIID @{ code_name="활성(수정)" } $TOKEN)
Check "코드아이템 수정 #2" (Req PATCH /code-items/$CIID @{ display_order=5 } $TOKEN)
Check "코드아이템 수정 #3" (Req PATCH /code-items/$CIID @{ code_name="ACTIVE" } $TOKEN)
Check "활성아이템 조회 #1" (Req GET /code-groups/$CGID/active-items $null $TOKEN)
Check "활성아이템 조회 #2" (Req GET /code-groups/$CGID/active-items $null $TOKEN)
Check "활성아이템 조회 #3" (Req GET /code-groups/$CGID/active-items $null $TOKEN)

# ============================================================
# 10. API
# ============================================================
Section "10. API"

$a1 = Check "API 생성 #1" (Req POST /apis @{ project_id=$PROJID; api_code="API1_$TS"; api_name="API1"; endpoint="/api/test1"; is_required_approval=0; response_view_type=1; display_order=10 } $TOKEN)
Check "API 생성 #2" (Req POST /apis @{ project_id=$PROJID; api_code="API2_$TS"; api_name="API2"; endpoint="/api/test2"; is_required_approval=1; response_view_type=2; display_order=20 } $TOKEN)
Check "API 생성 #3" (Req POST /apis @{ project_id=$PROJID; api_code="API3_$TS"; api_name="API3"; endpoint="/api/test3"; description="설명"; display_order=30 } $TOKEN)
Check "API 생성 실패 - 중복코드 #1" (Req POST /apis @{ project_id=$PROJID; api_code="API1_$TS"; api_name="중복"; endpoint="/x" } $TOKEN) 32001
Check "API 생성 실패 - 중복코드 #2" (Req POST /apis @{ project_id=$PROJID; api_code="API2_$TS"; api_name="중복"; endpoint="/x" } $TOKEN) 32001
Check "API 생성 실패 - 중복코드 #3" (Req POST /apis @{ project_id=$PROJID; api_code="API3_$TS"; api_name="중복"; endpoint="/x" } $TOKEN) 32001
Check "API 생성 실패 - 없는 프로젝트 #1" (Req POST /apis @{ project_id=99991; api_code="X1_$TS"; api_name="X"; endpoint="/x" } $TOKEN) 31002
Check "API 생성 실패 - 없는 프로젝트 #2" (Req POST /apis @{ project_id=99992; api_code="X2_$TS"; api_name="X"; endpoint="/x" } $TOKEN) 31002
Check "API 생성 실패 - 없는 프로젝트 #3" (Req POST /apis @{ project_id=99993; api_code="X3_$TS"; api_name="X"; endpoint="/x" } $TOKEN) 31002

# response_view_type=3(EDITABLE_GRID) — update_endpoint 필수
Check "API 생성 실패 - EDITABLE_GRID update_endpoint 누락 #1" (Req POST /apis @{ project_id=$PROJID; api_code="EG1_$TS"; api_name="EG"; endpoint="/x"; response_view_type=3 } $TOKEN) 30003
Check "API 생성 실패 - EDITABLE_GRID update_endpoint 누락 #2" (Req POST /apis @{ project_id=$PROJID; api_code="EG2_$TS"; api_name="EG"; endpoint="/x"; response_view_type=3 } $TOKEN) 30003
Check "API 생성 실패 - EDITABLE_GRID update_endpoint 누락 #3" (Req POST /apis @{ project_id=$PROJID; api_code="EG3_$TS"; api_name="EG"; endpoint="/x"; response_view_type=3 } $TOKEN) 30003

$egApi = Check "API 생성 - EDITABLE_GRID #1" (Req POST /apis @{ project_id=$PROJID; api_code="EG7_$TS"; api_name="EG본체"; endpoint="/api/eg1"; response_view_type=3; update_endpoint="/api/eg1-update" } $TOKEN)
Check "API 생성 - EDITABLE_GRID #2" (Req POST /apis @{ project_id=$PROJID; api_code="EG8_$TS"; api_name="EG본체"; endpoint="/api/eg2"; response_view_type=3; update_endpoint="/api/eg2-update" } $TOKEN)
Check "API 생성 - EDITABLE_GRID #3" (Req POST /apis @{ project_id=$PROJID; api_code="EG9_$TS"; api_name="EG본체"; endpoint="/api/eg3"; response_view_type=3; update_endpoint="/api/eg3-update" } $TOKEN)
if ($egApi.data.update_endpoint -ne "/api/eg1-update") { Write-Host "  [FAIL] update_endpoint 미반영 (actual=$($egApi.data.update_endpoint))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] update_endpoint 반영 확인" -ForegroundColor Green; $script:PASS++ }
$EGAPIID = $egApi.data.api_id

# 롤백 트리거: update_endpoint 변경 시 api_stage 강제 20 복구
$rEg1 = Check "EDITABLE_GRID api_stage 40 승급 #1" (Req PATCH /apis/$EGAPIID @{ api_stage=40 } $TOKEN)
Check         "EDITABLE_GRID api_stage 40 승급 #2" (Req PATCH /apis/$EGAPIID @{ api_stage=40 } $TOKEN)
Check         "EDITABLE_GRID api_stage 40 승급 #3" (Req PATCH /apis/$EGAPIID @{ api_stage=40 } $TOKEN)
if ($rEg1.data.api_stage -ne 40) { Write-Host "  [FAIL] EDITABLE_GRID api_stage=40 미반영 (actual=$($rEg1.data.api_stage))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] EDITABLE_GRID api_stage=40 반영 확인" -ForegroundColor Green; $script:PASS++ }

$rEg2 = Check "api_stage 롤백 (update_endpoint 변경) #1" (Req PATCH /apis/$EGAPIID @{ update_endpoint="/api/eg1-update-v2" } $TOKEN)
Check         "api_stage 롤백 (update_endpoint 변경) #2" (Req PATCH /apis/$EGAPIID @{ update_endpoint="/api/eg1-update-v2" } $TOKEN)
Check         "api_stage 롤백 (update_endpoint 변경) #3" (Req PATCH /apis/$EGAPIID @{ update_endpoint="/api/eg1-update-v2" } $TOKEN)
if ($rEg2.data.api_stage -ne 20) { Write-Host "  [FAIL] update_endpoint 변경 시 api_stage 롤백 미동작 (actual=$($rEg2.data.api_stage))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] update_endpoint 변경 시 api_stage 롤백 확인" -ForegroundColor Green; $script:PASS++ }

# response_view_type을 3에서 다른 값으로 바꾸면 update_endpoint는 자동으로 NULL 초기화된다
$rEg3 = Check "response_view_type 3→1 전환 시 update_endpoint 자동 초기화 #1" (Req PATCH /apis/$EGAPIID @{ response_view_type=1 } $TOKEN)
Check         "response_view_type 3→1 전환 시 update_endpoint 자동 초기화 #2" (Req PATCH /apis/$EGAPIID @{ response_view_type=1 } $TOKEN)
Check         "response_view_type 3→1 전환 시 update_endpoint 자동 초기화 #3" (Req PATCH /apis/$EGAPIID @{ response_view_type=1 } $TOKEN)
if ($null -ne $rEg3.data.update_endpoint) { Write-Host "  [FAIL] update_endpoint 자동 초기화 안됨 (actual=$($rEg3.data.update_endpoint))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] response_view_type 이탈 시 update_endpoint 자동 초기화 확인" -ForegroundColor Green; $script:PASS++ }

$APIID = $a1.data.api_id

Check "API 목록 조회 #1" (Req GET "/apis?project_id=$PROJID&page=1&page_size=20" $null $TOKEN)
Check "API 목록 조회 #2" (Req GET "/apis?project_id=$PROJID&page=1&page_size=20&status=1" $null $TOKEN)
Check "API 목록 조회 #3" (Req GET "/apis?project_id=$PROJID&page=1&page_size=20&api_stage=20" $null $TOKEN)
Check "사이드바 활성 API 조회 #1" (Req GET "/apis/active?project_id=$PROJID" $null $TOKEN)
Check "사이드바 활성 API 조회 #2" (Req GET "/apis/active?project_id=$PROJID" $null $TOKEN)
Check "사이드바 활성 API 조회 #3" (Req GET "/apis/active?project_id=$PROJID" $null $TOKEN)
Check "API 단건 조회 #1" (Req GET /apis/$APIID $null $TOKEN)
Check "API 단건 조회 #2" (Req GET /apis/$APIID $null $TOKEN)
Check "API 단건 조회 #3" (Req GET /apis/$APIID $null $TOKEN)
Check "API 단건 - 없는 ID #1" (Req GET /apis/99991 $null $TOKEN) 31006
Check "API 단건 - 없는 ID #2" (Req GET /apis/99992 $null $TOKEN) 31006
Check "API 단건 - 없는 ID #3" (Req GET /apis/99993 $null $TOKEN) 31006
Check "API 수정 #1" (Req PATCH /apis/$APIID @{ api_name="API1(수정)" } $TOKEN)
Check "API 수정 #2" (Req PATCH /apis/$APIID @{ description="설명추가" } $TOKEN)
Check "API 수정 #3" (Req PATCH /apis/$APIID @{ api_name="API1(최종)" } $TOKEN)
Check "API 수정 - 없는 ID #1" (Req PATCH /apis/99991 @{ api_name="X" } $TOKEN) 31006
Check "API 수정 - 없는 ID #2" (Req PATCH /apis/99992 @{ api_name="X" } $TOKEN) 31006
Check "API 수정 - 없는 ID #3" (Req PATCH /apis/99993 @{ api_name="X" } $TOKEN) 31006

# api_stage 승급: 20 → 30 → 40 (롤백 트리거 필드 변경 없음)
$r1 = Check "api_stage 30 승급 #1" (Req PATCH /apis/$APIID @{ api_stage=30 } $TOKEN)
Check       "api_stage 30 승급 #2" (Req PATCH /apis/$APIID @{ api_stage=30 } $TOKEN)
Check       "api_stage 30 승급 #3" (Req PATCH /apis/$APIID @{ api_stage=30 } $TOKEN)
if ($r1.data.api_stage -ne 30) { Write-Host "  [FAIL] api_stage=30 미반영 (actual=$($r1.data.api_stage))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] api_stage=30 반영 확인" -ForegroundColor Green; $script:PASS++ }
$r2 = Check "api_stage 40 승급 #1" (Req PATCH /apis/$APIID @{ api_stage=40 } $TOKEN)
Check       "api_stage 40 승급 #2" (Req PATCH /apis/$APIID @{ api_stage=40 } $TOKEN)
Check       "api_stage 40 승급 #3" (Req PATCH /apis/$APIID @{ api_stage=40 } $TOKEN)
if ($r2.data.api_stage -ne 40) { Write-Host "  [FAIL] api_stage=40 미반영 (actual=$($r2.data.api_stage))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] api_stage=40 반영 확인" -ForegroundColor Green; $script:PASS++ }

# 롤백 트리거: endpoint 변경 시 api_stage 강제 20 복구
$r3 = Check "api_stage 롤백 (endpoint 변경) #1" (Req PATCH /apis/$APIID @{ endpoint="/updated"; api_stage=40 } $TOKEN)
Check       "api_stage 롤백 (endpoint 변경) #2" (Req PATCH /apis/$APIID @{ endpoint="/updated"; api_stage=40 } $TOKEN)
Check       "api_stage 롤백 (endpoint 변경) #3" (Req PATCH /apis/$APIID @{ endpoint="/updated"; api_stage=40 } $TOKEN)
if ($r3.data.api_stage -ne 20) { Write-Host "  [FAIL] api_stage 롤백 미동작 (actual=$($r3.data.api_stage))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] api_stage 롤백 확인 (endpoint 변경 → 20)" -ForegroundColor Green; $script:PASS++ }

# 롤백 후 재승급: 20 → 40
$r4 = Check "api_stage 재승급 #1" (Req PATCH /apis/$APIID @{ api_stage=40 } $TOKEN)
Check       "api_stage 재승급 #2" (Req PATCH /apis/$APIID @{ api_stage=40 } $TOKEN)
Check       "api_stage 재승급 #3" (Req PATCH /apis/$APIID @{ api_stage=40 } $TOKEN)
if ($r4.data.api_stage -ne 40) { Write-Host "  [FAIL] api_stage 재승급 미반영 (actual=$($r4.data.api_stage))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] api_stage 재승급 확인" -ForegroundColor Green; $script:PASS++ }

# ============================================================
# 11. API REQUEST
# ============================================================
Section "11. API REQUEST"

$ar1 = Check "API Request 생성 #1" (Req POST /apis/$APIID/requests @{ parameter_name="user_id";    parameter_label="유저ID";   parameter_type=2; component_type=2; display_order=10 } $TOKEN)
Check "API Request 생성 #2" (Req POST /apis/$APIID/requests @{ parameter_name="status";     parameter_label="상태";     parameter_type=1; component_type=5; code_group_id=$CGID; display_order=20 } $TOKEN)
Check "API Request 생성 #3" (Req POST /apis/$APIID/requests @{ parameter_name="start_date"; parameter_label="시작일";   parameter_type=4; component_type=3; display_order=30 } $TOKEN)
Check "API Request 생성 실패 - 중복명 #1" (Req POST /apis/$APIID/requests @{ parameter_name="user_id";    parameter_label="중복"; parameter_type=1; component_type=1 } $TOKEN) 32001
Check "API Request 생성 실패 - 중복명 #2" (Req POST /apis/$APIID/requests @{ parameter_name="status";     parameter_label="중복"; parameter_type=1; component_type=1 } $TOKEN) 32001
Check "API Request 생성 실패 - 중복명 #3" (Req POST /apis/$APIID/requests @{ parameter_name="start_date"; parameter_label="중복"; parameter_type=1; component_type=1 } $TOKEN) 32001
Check "API Request 생성 실패 - SELECT+code_group_id=0 #1" (Req POST /apis/$APIID/requests @{ parameter_name="sel1"; parameter_label="선택1"; parameter_type=1; component_type=5; code_group_id=0 } $TOKEN) 30003
Check "API Request 생성 실패 - SELECT+code_group_id=0 #2" (Req POST /apis/$APIID/requests @{ parameter_name="sel2"; parameter_label="선택2"; parameter_type=1; component_type=6; code_group_id=0 } $TOKEN) 30003
Check "API Request 생성 실패 - SELECT+code_group_id=0 #3" (Req POST /apis/$APIID/requests @{ parameter_name="sel3"; parameter_label="선택3"; parameter_type=1; component_type=7; code_group_id=0 } $TOKEN) 30003
Check "API Request 생성 실패 - 없는 API #1" (Req POST /apis/99991/requests @{ parameter_name="x"; parameter_label="x"; parameter_type=1; component_type=1 } $TOKEN) 31006
Check "API Request 생성 실패 - 없는 API #2" (Req POST /apis/99992/requests @{ parameter_name="x"; parameter_label="x"; parameter_type=1; component_type=1 } $TOKEN) 31006
Check "API Request 생성 실패 - 없는 API #3" (Req POST /apis/99993/requests @{ parameter_name="x"; parameter_label="x"; parameter_type=1; component_type=1 } $TOKEN) 31006

$ARID = $ar1.data.api_request_id

Check "API Request 단건 조회 #1" (Req GET /api-requests/$ARID $null $TOKEN)
Check "API Request 단건 조회 #2" (Req GET /api-requests/$ARID $null $TOKEN)
Check "API Request 단건 조회 #3" (Req GET /api-requests/$ARID $null $TOKEN)
Check "API Request 단건 - 없는 ID #1" (Req GET /api-requests/99991 $null $TOKEN) 31007
Check "API Request 단건 - 없는 ID #2" (Req GET /api-requests/99992 $null $TOKEN) 31007
Check "API Request 단건 - 없는 ID #3" (Req GET /api-requests/99993 $null $TOKEN) 31007
Check "API Request 수정 #1" (Req PATCH /api-requests/$ARID @{ parameter_label="유저ID(수정)" } $TOKEN)
Check "API Request 수정 #2" (Req PATCH /api-requests/$ARID @{ description="설명추가" } $TOKEN)
Check "API Request 수정 #3" (Req PATCH /api-requests/$ARID @{ parameter_label="유저ID(최종)" } $TOKEN)
Check "API Request 수정 - 없는 ID #1" (Req PATCH /api-requests/99991 @{ parameter_label="X" } $TOKEN) 31007
Check "API Request 수정 - 없는 ID #2" (Req PATCH /api-requests/99992 @{ parameter_label="X" } $TOKEN) 31007
Check "API Request 수정 - 없는 ID #3" (Req PATCH /api-requests/99993 @{ parameter_label="X" } $TOKEN) 31007

# ============================================================
# 12. API RESPONSE
# ============================================================
Section "12. API RESPONSE"

$arp1 = Check "API Response 생성 #1" (Req POST /apis/$APIID/responses @{ parameter_name="result_code"; parameter_label="결과코드";   parameter_type=2; display_order=10 } $TOKEN)
Check "API Response 생성 #2" (Req POST /apis/$APIID/responses @{ parameter_name="result_msg";  parameter_label="결과메시지"; parameter_type=1; display_order=20 } $TOKEN)
Check "API Response 생성 #3" (Req POST /apis/$APIID/responses @{ parameter_name="data";        parameter_label="데이터";     parameter_type=6; display_order=30 } $TOKEN)
Check "API Response 생성 실패 - 중복명 #1" (Req POST /apis/$APIID/responses @{ parameter_name="result_code"; parameter_label="중복"; parameter_type=1 } $TOKEN) 32001
Check "API Response 생성 실패 - 중복명 #2" (Req POST /apis/$APIID/responses @{ parameter_name="result_msg";  parameter_label="중복"; parameter_type=1 } $TOKEN) 32001
Check "API Response 생성 실패 - 중복명 #3" (Req POST /apis/$APIID/responses @{ parameter_name="data";        parameter_label="중복"; parameter_type=1 } $TOKEN) 32001
Check "API Response 생성 실패 - 없는 API #1" (Req POST /apis/99991/responses @{ parameter_name="x"; parameter_label="x"; parameter_type=1 } $TOKEN) 31006
Check "API Response 생성 실패 - 없는 API #2" (Req POST /apis/99992/responses @{ parameter_name="x"; parameter_label="x"; parameter_type=1 } $TOKEN) 31006
Check "API Response 생성 실패 - 없는 API #3" (Req POST /apis/99993/responses @{ parameter_name="x"; parameter_label="x"; parameter_type=1 } $TOKEN) 31006

$ARSPID = $arp1.data.api_response_id

Check "API Response 단건 조회 #1" (Req GET /api-responses/$ARSPID $null $TOKEN)
Check "API Response 단건 조회 #2" (Req GET /api-responses/$ARSPID $null $TOKEN)
Check "API Response 단건 조회 #3" (Req GET /api-responses/$ARSPID $null $TOKEN)
Check "API Response 단건 - 없는 ID #1" (Req GET /api-responses/99991 $null $TOKEN) 31008
Check "API Response 단건 - 없는 ID #2" (Req GET /api-responses/99992 $null $TOKEN) 31008
Check "API Response 단건 - 없는 ID #3" (Req GET /api-responses/99993 $null $TOKEN) 31008
Check "API Response 수정 #1" (Req PATCH /api-responses/$ARSPID @{ parameter_label="결과코드(수정)" } $TOKEN)
Check "API Response 수정 #2" (Req PATCH /api-responses/$ARSPID @{ description="설명추가" } $TOKEN)
Check "API Response 수정 #3" (Req PATCH /api-responses/$ARSPID @{ parameter_label="결과코드(최종)" } $TOKEN)
Check "API Response 수정 - 없는 ID #1" (Req PATCH /api-responses/99991 @{ parameter_label="X" } $TOKEN) 31008
Check "API Response 수정 - 없는 ID #2" (Req PATCH /api-responses/99992 @{ parameter_label="X" } $TOKEN) 31008
Check "API Response 수정 - 없는 ID #3" (Req PATCH /api-responses/99993 @{ parameter_label="X" } $TOKEN) 31008

# ============================================================
# 13. API EXECUTION
# ============================================================
Section "13. API EXECUTION"

# --- 역할별 토큰 취득 ---
$TOKEN_DEV = (Req POST /auth/login @{ login_id="dev"; password="1234" }).data.access_token
$TOKEN_APV = (Req POST /auth/login @{ login_id="apv"; password="1234" }).data.access_token
$TOKEN_OP  = (Req POST /auth/login @{ login_id="op";  password="1234" }).data.access_token

# --- 실행 테스트 전용 프로젝트 (api_base_url → test_game_server, 포트 3100) ---
$ep      = Check "실행테스트 프로젝트 생성" (Req POST /projects @{ company_id=2; project_code="EXEC_$TS"; project_name="실행테스트프로젝트"; api_base_url="http://localhost:3100/api" } $TOKEN)
$EXEC_PID = $ep.data.project_id

Check "역할 부여 - dev" (Req POST /user-roles @{ user_id=2; project_id=$EXEC_PID; role_code=20 } $TOKEN)
Check "역할 부여 - apv" (Req POST /user-roles @{ user_id=3; project_id=$EXEC_PID; role_code=30 } $TOKEN)
Check "역할 부여 - op"  (Req POST /user-roles @{ user_id=4; project_id=$EXEC_PID; role_code=40 } $TOKEN)

# --- 실행용 API 생성 ---
# 즉시실행: api_stage=40(운영), is_required_approval=0 → 전체 역할 즉시 HTTP 호출
# SP_CREATE_API는 api_stage를 항상 20으로 생성 → PATCH로 40 승급
$ea1 = Check "즉시실행 API 생성" (Req POST /apis @{ project_id=$EXEC_PID; api_code="IMMED_$TS"; api_name="즉시실행API"; endpoint="/get-user"; is_required_approval=0 } $TOKEN)
$EAID_IMMED = $ea1.data.api_id
Check "즉시실행 API api_stage=40" (Req PATCH /apis/$EAID_IMMED @{ api_stage=40 } $TOKEN)

# 승인필요: api_stage=40(운영), is_required_approval=1 → OP는 PENDING 생성
$ea2 = Check "승인필요 API 생성" (Req POST /apis @{ project_id=$EXEC_PID; api_code="APPR_$TS";  api_name="승인필요API"; endpoint="/get-user"; is_required_approval=1 } $TOKEN)
$EAID_APPR = $ea2.data.api_id
Check "승인필요 API api_stage=40" (Req PATCH /apis/$EAID_APPR @{ api_stage=40 } $TOKEN)

# 개발단계: api_stage=20(기본값) → SA/DEV만 실행 가능
$ea3 = Check "개발단계 API 생성" (Req POST /apis @{ project_id=$EXEC_PID; api_code="STG20_$TS"; api_name="개발단계API"; endpoint="/get-user"; is_required_approval=0 } $TOKEN)
$EAID_STG20 = $ea3.data.api_id

# -------------------------------------------------------
# Flow A: 즉시실행 — SA / DEV / APV / OP (api_stage=40, approval=0)
# -------------------------------------------------------
$ex_sa = Check "즉시실행 SA  #1" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check          "즉시실행 SA  #2" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check          "즉시실행 SA  #3" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check "즉시실행 DEV #1" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_DEV)
Check "즉시실행 DEV #2" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_DEV)
Check "즉시실행 DEV #3" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_DEV)
Check "즉시실행 APV #1" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_APV)
Check "즉시실행 APV #2" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_APV)
Check "즉시실행 APV #3" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_APV)
Check "즉시실행 OP  #1" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
Check "즉시실행 OP  #2" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
Check "즉시실행 OP  #3" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
$EX_SA_ID = $ex_sa.data.api_execution_id
if ($ex_sa.data.is_update_execution -ne 0) { Write-Host "  [FAIL] 일반 실행인데 is_update_execution!=0 (actual=$($ex_sa.data.is_update_execution))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] 일반 실행 is_update_execution=0 확인" -ForegroundColor Green; $script:PASS++ }

# -------------------------------------------------------
# Flow A2: EDITABLE_GRID 저장(is_update=1) 실행 — api.endpoint 대신 api.update_endpoint를 호출하고
# api_execution.is_update_execution=1로 스냅샷된다. update_endpoint를 test_game_server의 실제
# 엔드포인트(/get-user)로 두어 저장 파이프라인이 실제로 그 URL을 호출하는지까지 검증한다.
# -------------------------------------------------------
$egSave = Check "EDITABLE_GRID API 생성(저장 실행 검증용)" (Req POST /apis @{ project_id=$EXEC_PID; api_code="EGSAVE_$TS"; api_name="EG저장검증"; endpoint="/get-user-list"; response_view_type=3; update_endpoint="/get-user" } $TOKEN)
$EAID_EGSAVE = $egSave.data.api_id
Check "EDITABLE_GRID 저장검증 API api_stage=40" (Req PATCH /apis/$EAID_EGSAVE @{ api_stage=40 } $TOKEN)

$egEx1 = Check "EDITABLE_GRID 저장 실행(is_update=1) #1" (Req POST /apis/$EAID_EGSAVE/execute @{ request_json=@{ data=@(@{ user_id=1 }) }; is_update=1 } $TOKEN)
Check          "EDITABLE_GRID 저장 실행(is_update=1) #2" (Req POST /apis/$EAID_EGSAVE/execute @{ request_json=@{ data=@(@{ user_id=1 }) }; is_update=1 } $TOKEN)
Check          "EDITABLE_GRID 저장 실행(is_update=1) #3" (Req POST /apis/$EAID_EGSAVE/execute @{ request_json=@{ data=@(@{ user_id=1 }) }; is_update=1 } $TOKEN)
if ($egEx1.data.is_update_execution -ne 1) { Write-Host "  [FAIL] 저장 실행인데 is_update_execution!=1 (actual=$($egEx1.data.is_update_execution))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] 저장 실행 is_update_execution=1 확인" -ForegroundColor Green; $script:PASS++ }
if ($egEx1.data.endpoint -ne "/get-user") { Write-Host "  [FAIL] 저장 실행 endpoint 스냅샷이 update_endpoint가 아님 (actual=$($egEx1.data.endpoint))" -ForegroundColor Red; $script:FAIL++ } else { Write-Host "  [PASS] 저장 실행 endpoint=update_endpoint 스냅샷 확인" -ForegroundColor Green; $script:PASS++ }

# is_update=1인데 response_view_type != 3 이면 30003
Check "저장 실행 실패 - response_view_type!=3 #1" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ data=@() }; is_update=1 } $TOKEN) 30003
Check "저장 실행 실패 - response_view_type!=3 #2" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ data=@() }; is_update=1 } $TOKEN) 30003
Check "저장 실행 실패 - response_view_type!=3 #3" (Req POST /apis/$EAID_IMMED/execute @{ request_json=@{ data=@() }; is_update=1 } $TOKEN) 30003

# -------------------------------------------------------
# Flow B: api_stage 접근 제어 (api_stage=20 → SA/DEV만 가능)
# -------------------------------------------------------
Check "api_stage=20 SA  실행 #1" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check "api_stage=20 SA  실행 #2" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check "api_stage=20 SA  실행 #3" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check "api_stage=20 DEV 실행 #1" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_DEV)
Check "api_stage=20 DEV 실행 #2" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_DEV)
Check "api_stage=20 DEV 실행 #3" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_DEV)
Check "api_stage=20 APV 차단 #1" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_APV) 20001
Check "api_stage=20 APV 차단 #2" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_APV) 20001
Check "api_stage=20 APV 차단 #3" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_APV) 20001
Check "api_stage=20 OP  차단 #1" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)  20001
Check "api_stage=20 OP  차단 #2" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)  20001
Check "api_stage=20 OP  차단 #3" (Req POST /apis/$EAID_STG20/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)  20001

# -------------------------------------------------------
# Flow C: PENDING → 승인 → SUCCESS  (OP 실행, SA 승인)
# -------------------------------------------------------
$pend1 = Check "PENDING 생성 OP #1" (Req POST /apis/$EAID_APPR/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
$pend2 = Check "PENDING 생성 OP #2" (Req POST /apis/$EAID_APPR/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
$pend3 = Check "PENDING 생성 OP #3" (Req POST /apis/$EAID_APPR/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
$PEND1_ID = $pend1.data.api_execution_id
$PEND2_ID = $pend2.data.api_execution_id
$PEND3_ID = $pend3.data.api_execution_id

Check "PENDING 목록 SA  #1" (Req GET "/api-executions/pending?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN)
Check "PENDING 목록 SA  #2" (Req GET "/api-executions/pending?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN)
Check "PENDING 목록 SA  #3" (Req GET "/api-executions/pending?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN)
Check "PENDING 목록 APV #1" (Req GET "/api-executions/pending?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_APV)
Check "PENDING 목록 APV #2" (Req GET "/api-executions/pending?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_APV)
Check "PENDING 목록 APV #3" (Req GET "/api-executions/pending?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_APV)

Check "승인 SA #1" (Req POST /api-executions/$PEND1_ID/approve $null $TOKEN)
Check "승인 SA #2" (Req POST /api-executions/$PEND1_ID/approve $null $TOKEN) 31009  # 이미 처리된 건
Check "승인 SA #3" (Req POST /api-executions/$PEND1_ID/approve $null $TOKEN) 31009

# -------------------------------------------------------
# Flow D: PENDING → 반려  (OP 실행, APV 반려)
# -------------------------------------------------------
Check "반려 APV #1" (Req POST /api-executions/$PEND2_ID/reject @{ reject_reason="테스트 반려" } $TOKEN_APV)
Check "반려 APV #2" (Req POST /api-executions/$PEND2_ID/reject @{ reject_reason="재시도" }     $TOKEN_APV) 31009
Check "반려 APV #3" (Req POST /api-executions/$PEND2_ID/reject @{ reject_reason="재시도" }     $TOKEN_APV) 31009

# -------------------------------------------------------
# Flow E: PENDING → 취소  (OP 본인만 가능)
# -------------------------------------------------------
# 타인(SA)이 먼저 시도 → 차단
Check "취소 타인 차단 SA #1" (Req POST /api-executions/$PEND3_ID/cancel @{ reject_reason="타인취소" } $TOKEN)    31009
Check "취소 타인 차단 SA #2" (Req POST /api-executions/$PEND3_ID/cancel @{ reject_reason="타인취소" } $TOKEN)    31009
Check "취소 타인 차단 SA #3" (Req POST /api-executions/$PEND3_ID/cancel @{ reject_reason="타인취소" } $TOKEN)    31009
# 본인(OP) 취소 → 성공
Check "취소 OP 본인 #1" (Req POST /api-executions/$PEND3_ID/cancel @{ reject_reason="사용자 취소" } $TOKEN_OP)
Check "취소 OP 본인 #2" (Req POST /api-executions/$PEND3_ID/cancel @{ reject_reason="재시도" }     $TOKEN_OP) 31009
Check "취소 OP 본인 #3" (Req POST /api-executions/$PEND3_ID/cancel @{ reject_reason="재시도" }     $TOKEN_OP) 31009

# -------------------------------------------------------
# Flow F: 실행 이력 조회 / OPERATOR 가시성
# -------------------------------------------------------
Check "실행 상세 SA  #1" (Req GET /api-executions/$EX_SA_ID $null $TOKEN)
Check "실행 상세 SA  #2" (Req GET /api-executions/$EX_SA_ID $null $TOKEN)
Check "실행 상세 SA  #3" (Req GET /api-executions/$EX_SA_ID $null $TOKEN)
# OP가 SA의 실행 이력 조회 → 본인 건 아니므로 차단
Check "실행 상세 OP→SA건 차단 #1" (Req GET /api-executions/$EX_SA_ID $null $TOKEN_OP) 31009
Check "실행 상세 OP→SA건 차단 #2" (Req GET /api-executions/$EX_SA_ID $null $TOKEN_OP) 31009
Check "실행 상세 OP→SA건 차단 #3" (Req GET /api-executions/$EX_SA_ID $null $TOKEN_OP) 31009
Check "실행 이력 목록 SA  #1" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN)
Check "실행 이력 목록 SA  #2" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN)
Check "실행 이력 목록 SA  #3" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN)
Check "실행 이력 목록 DEV #1" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_DEV)
Check "실행 이력 목록 DEV #2" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_DEV)
Check "실행 이력 목록 DEV #3" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_DEV)
# OP: request_user_id 자동 강제 적용 → 본인 건만 반환
Check "실행 이력 목록 OP  #1" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_OP)
Check "실행 이력 목록 OP  #2" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_OP)
Check "실행 이력 목록 OP  #3" (Req GET "/api-executions?project_id=$EXEC_PID&page=1&page_size=20" $null $TOKEN_OP)
Check "실행 상세 없는 ID #1" (Req GET /api-executions/99991 $null $TOKEN) 31009
Check "실행 상세 없는 ID #2" (Req GET /api-executions/99992 $null $TOKEN) 31009
Check "실행 상세 없는 ID #3" (Req GET /api-executions/99993 $null $TOKEN) 31009

# ============================================================
# 13A. API EXECUTION 프로젝트 스코핑 검증
# ============================================================
# 세션 role_code(가진 프로젝트 중 최고 권한)만으로 실행 생성(api_stage 게이트)·승인·반려를 판정하면,
# 다른 프로젝트에서 얻은 권한으로 이 프로젝트의 게이트를 통과할 수 있었던 결함(SP_CREATE_API_EXECUTION,
# SP_APPROVE_API_EXECUTION, SP_REJECT_API_EXECUTION 수정 건)을 검증한다.
Section "13A. API EXECUTION 프로젝트 스코핑 검증"

$spA = Check "스코핑 프로젝트A 생성" (Req POST /projects @{ company_id=$CID; project_code="SCOPEA_$TS"; project_name="ScopeProjectA"; api_base_url="http://localhost:3100/api" } $TOKEN)
$SCOPE_PID_A = $spA.data.project_id
$spB = Check "스코핑 프로젝트B 생성" (Req POST /projects @{ company_id=$CID; project_code="SCOPEB_$TS"; project_name="ScopeProjectB"; api_base_url="http://localhost:3100/api" } $TOKEN)
$SCOPE_PID_B = $spB.data.project_id

$SU_EXEC = "scopeexec_$TS"; $SU_APV = "scopeapv_$TS"; $SU_OP = "scopeop_$TS"
Check "스코핑 사용자 가입 - exec" (Req POST /auth/signup @{ company_id=$CID; login_id=$SU_EXEC; password="test1234!"; user_name="ScopeExecUser"; email="scopeexec_${TS}@test.com"; phone_number="010-1000-0001" })
Check "스코핑 사용자 가입 - apv"  (Req POST /auth/signup @{ company_id=$CID; login_id=$SU_APV;  password="test1234!"; user_name="ScopeApvUser";  email="scopeapv_${TS}@test.com";  phone_number="010-1000-0002" })
Check "스코핑 사용자 가입 - op"   (Req POST /auth/signup @{ company_id=$CID; login_id=$SU_OP;   password="test1234!"; user_name="ScopeOpUser";   email="scopeop_${TS}@test.com";   phone_number="010-1000-0003" })

$scopeUl    = Req GET "/users?page=1&page_size=100" $null $TOKEN
$scopeUsers = $scopeUl.data.items
$SUID_EXEC = ($scopeUsers | Where-Object { $_.login_id -eq $SU_EXEC }).user_id
$SUID_APV  = ($scopeUsers | Where-Object { $_.login_id -eq $SU_APV  }).user_id
$SUID_OP   = ($scopeUsers | Where-Object { $_.login_id -eq $SU_OP   }).user_id

Check "스코핑 사용자 승인 - exec" (Req POST /users/$SUID_EXEC/approve $null $TOKEN)
Check "스코핑 사용자 승인 - apv"  (Req POST /users/$SUID_APV/approve $null $TOKEN)
Check "스코핑 사용자 승인 - op"   (Req POST /users/$SUID_OP/approve $null $TOKEN)

# exec: A에서 실제 DEVELOPER(20), B에서 실제 APPROVER(30) — 세션 role_code는 MIN(20,30)=20(DEVELOPER)
Check "역할 부여 - exec@A DEVELOPER" (Req POST /user-roles @{ user_id=$SUID_EXEC; project_id=$SCOPE_PID_A; role_code=20 } $TOKEN)
Check "역할 부여 - exec@B APPROVER" (Req POST /user-roles @{ user_id=$SUID_EXEC; project_id=$SCOPE_PID_B; role_code=30 } $TOKEN)
# apv: A에서만 실제 APPROVER(30), B에는 role 자체가 없음
Check "역할 부여 - apv@A APPROVER"  (Req POST /user-roles @{ user_id=$SUID_APV; project_id=$SCOPE_PID_A; role_code=30 } $TOKEN)
# op: A, B 둘 다 OPERATOR(40) — 승인대기 생성용
Check "역할 부여 - op@A OPERATOR"   (Req POST /user-roles @{ user_id=$SUID_OP; project_id=$SCOPE_PID_A; role_code=40 } $TOKEN)
Check "역할 부여 - op@B OPERATOR"   (Req POST /user-roles @{ user_id=$SUID_OP; project_id=$SCOPE_PID_B; role_code=40 } $TOKEN)

$TOKEN_SCOPE_EXEC = (Req POST /auth/login @{ login_id=$SU_EXEC; password="test1234!" }).data.access_token
$TOKEN_SCOPE_APV  = (Req POST /auth/login @{ login_id=$SU_APV;  password="test1234!" }).data.access_token
$TOKEN_SCOPE_OP   = (Req POST /auth/login @{ login_id=$SU_OP;   password="test1234!" }).data.access_token

# --- 실행 게이트(api_stage=20, 신규 생성 시 기본값) 테스트용 API ---
$eaA = Check "스코핑 stage20 API 생성 - A" (Req POST /apis @{ project_id=$SCOPE_PID_A; api_code="SCOPE_STG20_A_$TS"; api_name="ScopeStage20A"; endpoint="/get-user"; is_required_approval=0 } $TOKEN)
$EA_STG20_A = $eaA.data.api_id
$eaB = Check "스코핑 stage20 API 생성 - B" (Req POST /apis @{ project_id=$SCOPE_PID_B; api_code="SCOPE_STG20_B_$TS"; api_name="ScopeStage20B"; endpoint="/get-user"; is_required_approval=0 } $TOKEN)
$EA_STG20_B = $eaB.data.api_id

# exec: A에서는 실제 DEVELOPER이므로 stage20 정상 실행
Check "스코핑 실행 - 본인프로젝트(A) 정상 #1" (Req POST /apis/$EA_STG20_A/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_EXEC)
Check "스코핑 실행 - 본인프로젝트(A) 정상 #2" (Req POST /apis/$EA_STG20_A/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_EXEC)
Check "스코핑 실행 - 본인프로젝트(A) 정상 #3" (Req POST /apis/$EA_STG20_A/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_EXEC)
# exec: B에서는 실제 APPROVER(30)일 뿐이라 stage20 실행 불가해야 함
# (세션 role_code=20을 그대로 신뢰하던 구버전 SP였다면 여기서 잘못 허용됨 — 회귀 검증 포인트)
Check "스코핑 실행 - 교차프로젝트(B) 차단 #1" (Req POST /apis/$EA_STG20_B/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_EXEC) 20001
Check "스코핑 실행 - 교차프로젝트(B) 차단 #2" (Req POST /apis/$EA_STG20_B/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_EXEC) 20001
Check "스코핑 실행 - 교차프로젝트(B) 차단 #3" (Req POST /apis/$EA_STG20_B/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_EXEC) 20001
# SUPER_ADMIN은 B에 user_role이 전혀 없어도 항상 통과해야 함
Check "스코핑 실행 - SUPER_ADMIN B 정상 #1" (Req POST /apis/$EA_STG20_B/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check "스코핑 실행 - SUPER_ADMIN B 정상 #2" (Req POST /apis/$EA_STG20_B/execute @{ request_json=@{ user_id=1 } } $TOKEN)
Check "스코핑 실행 - SUPER_ADMIN B 정상 #3" (Req POST /apis/$EA_STG20_B/execute @{ request_json=@{ user_id=1 } } $TOKEN)

# --- 승인/반려 게이트 테스트용 API (승인필요 + OPERATOR 실행 → PENDING) ---
$eapprA = Check "스코핑 승인필요 API 생성 - A" (Req POST /apis @{ project_id=$SCOPE_PID_A; api_code="SCOPE_APPR_A_$TS"; api_name="ScopeApprA"; endpoint="/get-user"; is_required_approval=1 } $TOKEN)
$EA_APPR_A = $eapprA.data.api_id
Check "스코핑 승인필요 API stage40 - A" (Req PATCH /apis/$EA_APPR_A @{ api_stage=40 } $TOKEN)
$eapprB = Check "스코핑 승인필요 API 생성 - B" (Req POST /apis @{ project_id=$SCOPE_PID_B; api_code="SCOPE_APPR_B_$TS"; api_name="ScopeApprB"; endpoint="/get-user"; is_required_approval=1 } $TOKEN)
$EA_APPR_B = $eapprB.data.api_id
Check "스코핑 승인필요 API stage40 - B" (Req PATCH /apis/$EA_APPR_B @{ api_stage=40 } $TOKEN)

$pendA  = Check "스코핑 승인대기 생성 - A"        (Req POST /apis/$EA_APPR_A/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_OP)
$SCOPE_PEND_A = $pendA.data.api_execution_id
$pendB1 = Check "스코핑 승인대기 생성 - B(반려용)" (Req POST /apis/$EA_APPR_B/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_OP)
$SCOPE_PEND_B1 = $pendB1.data.api_execution_id
$pendB2 = Check "스코핑 승인대기 생성 - B(승인용)" (Req POST /apis/$EA_APPR_B/execute @{ request_json=@{ user_id=1 } } $TOKEN_SCOPE_OP)
$SCOPE_PEND_B2 = $pendB2.data.api_execution_id

# apv: A에서는 실제 APPROVER이므로 정상 승인
Check "스코핑 승인 - 본인프로젝트(A) 정상" (Req POST /api-executions/$SCOPE_PEND_A/approve $null $TOKEN_SCOPE_APV)
# apv: B에는 role 자체가 없음 — 세션 role_code(30, A의 APPROVER)만으로 통과하면 회귀
Check "스코핑 반려 - 교차프로젝트(B) 차단 #1" (Req POST /api-executions/$SCOPE_PEND_B1/reject @{ reject_reason="cross-project attempt" } $TOKEN_SCOPE_APV) 31009
Check "스코핑 반려 - 교차프로젝트(B) 차단 #2" (Req POST /api-executions/$SCOPE_PEND_B1/reject @{ reject_reason="cross-project attempt" } $TOKEN_SCOPE_APV) 31009
Check "스코핑 반려 - 교차프로젝트(B) 차단 #3" (Req POST /api-executions/$SCOPE_PEND_B1/reject @{ reject_reason="cross-project attempt" } $TOKEN_SCOPE_APV) 31009
Check "스코핑 승인 - 교차프로젝트(B) 차단 #1" (Req POST /api-executions/$SCOPE_PEND_B2/approve $null $TOKEN_SCOPE_APV) 31009
Check "스코핑 승인 - 교차프로젝트(B) 차단 #2" (Req POST /api-executions/$SCOPE_PEND_B2/approve $null $TOKEN_SCOPE_APV) 31009
Check "스코핑 승인 - 교차프로젝트(B) 차단 #3" (Req POST /api-executions/$SCOPE_PEND_B2/approve $null $TOKEN_SCOPE_APV) 31009
# SUPER_ADMIN은 B에 user_role이 없어도 정상 승인 가능해야 함
Check "스코핑 승인 - SUPER_ADMIN B 정상" (Req POST /api-executions/$SCOPE_PEND_B2/approve $null $TOKEN)

# ============================================================
# 13B. API EXECUTION 조회 스코핑 검증 (company 단위 → project 단위로 좁힘)
# ============================================================
# 기존엔 project.company_id 일치만 검사해 같은 회사면 role 없는 프로젝트의 실행이력도 조회 가능했다.
# apv는 A에서만 실제 APPROVER(30), B에는 role 자체가 없음 — user_role 기준으로 조회도 차단되어야 한다.
# SCOPE_PEND_B1은 위 반려 시도가 31009로 차단되어 여전히 PENDING(10) 상태로 남아있다.
Section "13B. API EXECUTION 조회 스코핑 검증"

Check "실행이력 단건조회 - 본인프로젝트(A) 정상 #1" (Req GET /api-executions/$SCOPE_PEND_A $null $TOKEN_SCOPE_APV)
Check "실행이력 단건조회 - 본인프로젝트(A) 정상 #2" (Req GET /api-executions/$SCOPE_PEND_A $null $TOKEN_SCOPE_APV)
Check "실행이력 단건조회 - 본인프로젝트(A) 정상 #3" (Req GET /api-executions/$SCOPE_PEND_A $null $TOKEN_SCOPE_APV)
Check "실행이력 단건조회 - 교차프로젝트(B) 차단 #1" (Req GET /api-executions/$SCOPE_PEND_B2 $null $TOKEN_SCOPE_APV) 20001
Check "실행이력 단건조회 - 교차프로젝트(B) 차단 #2" (Req GET /api-executions/$SCOPE_PEND_B2 $null $TOKEN_SCOPE_APV) 20001
Check "실행이력 단건조회 - 교차프로젝트(B) 차단 #3" (Req GET /api-executions/$SCOPE_PEND_B2 $null $TOKEN_SCOPE_APV) 20001
Check "실행이력 단건조회 - SUPER_ADMIN B 정상 #1" (Req GET /api-executions/$SCOPE_PEND_B2 $null $TOKEN)
Check "실행이력 단건조회 - SUPER_ADMIN B 정상 #2" (Req GET /api-executions/$SCOPE_PEND_B2 $null $TOKEN)
Check "실행이력 단건조회 - SUPER_ADMIN B 정상 #3" (Req GET /api-executions/$SCOPE_PEND_B2 $null $TOKEN)

$elA = Req GET "/api-executions?project_id=$SCOPE_PID_A&page=1&page_size=20" $null $TOKEN_SCOPE_APV
if ($elA.data.total_count -lt 1) { $script:FAIL++; Write-Host "  [FAIL] 실행이력 목록 본인프로젝트(A) 조회 실패 (total_count=$($elA.data.total_count))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] 실행이력 목록 본인프로젝트(A) 조회 확인 (total_count=$($elA.data.total_count))" -ForegroundColor Green }

Check "실행이력 목록 교차프로젝트(B) 차단 #1" (Req GET "/api-executions?project_id=$SCOPE_PID_B&page=1&page_size=20" $null $TOKEN_SCOPE_APV) 20001
Check "실행이력 목록 교차프로젝트(B) 차단 #2" (Req GET "/api-executions?project_id=$SCOPE_PID_B&page=1&page_size=20" $null $TOKEN_SCOPE_APV) 20001
Check "실행이력 목록 교차프로젝트(B) 차단 #3" (Req GET "/api-executions?project_id=$SCOPE_PID_B&page=1&page_size=20" $null $TOKEN_SCOPE_APV) 20001

Check "승인대기 목록 교차프로젝트(B) 차단 #1" (Req GET "/api-executions/pending?project_id=$SCOPE_PID_B&page=1&page_size=20" $null $TOKEN_SCOPE_APV) 20001
Check "승인대기 목록 교차프로젝트(B) 차단 #2" (Req GET "/api-executions/pending?project_id=$SCOPE_PID_B&page=1&page_size=20" $null $TOKEN_SCOPE_APV) 20001
Check "승인대기 목록 교차프로젝트(B) 차단 #3" (Req GET "/api-executions/pending?project_id=$SCOPE_PID_B&page=1&page_size=20" $null $TOKEN_SCOPE_APV) 20001

$penBSA = Req GET "/api-executions/pending?project_id=$SCOPE_PID_B&page=1&page_size=20" $null $TOKEN
if ($penBSA.data.total_count -lt 1) { $script:FAIL++; Write-Host "  [FAIL] SUPER_ADMIN 승인대기 목록(B) 조회 실패 (실제로 SCOPE_PEND_B1이 PENDING으로 남아있어야 함)" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] SUPER_ADMIN 승인대기 목록(B) 조회 확인 (total_count=$($penBSA.data.total_count))" -ForegroundColor Green }

# ============================================================
# 13C. API EXECUTION 멱등 키 / 다시 보내기
# ============================================================
# CI에는 test_game_server가 없으므로, 응답이 오지 않는 주소(127.0.0.1:1)를 향한 프로젝트로
# "결과를 모르는 실패(is_result_unknown=1)" 상태를 로컬/CI 동일하게 재현한다(연결 거부 → 무응답과 동일 분류).
Section "13C. API EXECUTION 멱등 키 / 다시 보내기"

$rp = Check "다시보내기 테스트 프로젝트 생성" (Req POST /projects @{ company_id=2; project_code="RETRY_$TS"; project_name="RetryTestProject"; api_base_url="http://127.0.0.1:1" } $TOKEN)
$RETRY_PID = $rp.data.project_id

Check "역할 부여 - dev@retry" (Req POST /user-roles @{ user_id=2; project_id=$RETRY_PID; role_code=20 } $TOKEN)
Check "역할 부여 - apv@retry" (Req POST /user-roles @{ user_id=3; project_id=$RETRY_PID; role_code=30 } $TOKEN)
Check "역할 부여 - op@retry"  (Req POST /user-roles @{ user_id=4; project_id=$RETRY_PID; role_code=40 } $TOKEN)

# OPERATOR 본인-vs-타인 검증용 제2 operator
$RU_OP2 = "retryop2_$TS"
Check "다시보내기 사용자 가입 - op2" (Req POST /auth/signup @{ company_id=2; login_id=$RU_OP2; password="test1234!"; user_name="RetryOp2"; email="retryop2_${TS}@test.com"; phone_number="010-2000-0001" })
$ru2List = Req GET "/users?page=1&page_size=100" $null $TOKEN
$RUID_OP2 = ($ru2List.data.items | Where-Object { $_.login_id -eq $RU_OP2 }).user_id
Check "다시보내기 사용자 승인 - op2" (Req POST /users/$RUID_OP2/approve $null $TOKEN)
Check "역할 부여 - op2@retry" (Req POST /user-roles @{ user_id=$RUID_OP2; project_id=$RETRY_PID; role_code=40 } $TOKEN)
$TOKEN_RETRY_OP2 = (Req POST /auth/login @{ login_id=$RU_OP2; password="test1234!" }).data.access_token

# --- 즉시실행 API (연결 실패 유도) ---
$ria = Check "다시보내기 즉시실행 API 생성" (Req POST /apis @{ project_id=$RETRY_PID; api_code="RETRY_IMMED_$TS"; api_name="RetryImmedAPI"; endpoint="/get-user"; is_required_approval=0 } $TOKEN)
$RAID_IMMED = $ria.data.api_id
Check "다시보내기 즉시실행 API stage40" (Req PATCH /apis/$RAID_IMMED @{ api_stage=40 } $TOKEN)

# -------------------------------------------------------
# Flow G: 연결 실패 → is_result_unknown=1, is_retryable=1, idempotency_key 미노출
# -------------------------------------------------------
$g1 = Check "연결실패 실행 OP" (Req POST /apis/$RAID_IMMED/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
CheckEq "연결실패 실행 status=50"             $g1.data.status 50
CheckEq "연결실패 실행 is_result_unknown=1"   $g1.data.is_result_unknown 1
CheckEq "연결실패 실행 is_retryable=1"        $g1.data.is_retryable 1
CheckEq "연결실패 실행 응답에 idempotency_key 미노출" ($g1.data.PSObject.Properties.Name -contains "idempotency_key") $false
$RETRY_EXEC_ID = $g1.data.api_execution_id

# -------------------------------------------------------
# Flow H: 다시 보내기 권한 — 본인(OP)만 가능, 타인/교차프로젝트는 31009
# -------------------------------------------------------
Check "다시보내기 차단 - 타인(OP2) #1" (Req POST /api-executions/$RETRY_EXEC_ID/retry $null $TOKEN_RETRY_OP2) 31009
Check "다시보내기 차단 - 타인(OP2) #2" (Req POST /api-executions/$RETRY_EXEC_ID/retry $null $TOKEN_RETRY_OP2) 31009
Check "다시보내기 차단 - 타인(OP2) #3" (Req POST /api-executions/$RETRY_EXEC_ID/retry $null $TOKEN_RETRY_OP2) 31009
# $TOKEN_SCOPE_EXEC(13A)는 SCOPE_PID_A/B에만 역할이 있고 RETRY_PID에는 역할이 없음 — 교차 프로젝트 차단
Check "다시보내기 차단 - 교차프로젝트 역할자 #1" (Req POST /api-executions/$RETRY_EXEC_ID/retry $null $TOKEN_SCOPE_EXEC) 31009
Check "다시보내기 차단 - 교차프로젝트 역할자 #2" (Req POST /api-executions/$RETRY_EXEC_ID/retry $null $TOKEN_SCOPE_EXEC) 31009
Check "다시보내기 차단 - 교차프로젝트 역할자 #3" (Req POST /api-executions/$RETRY_EXEC_ID/retry $null $TOKEN_SCOPE_EXEC) 31009

$listBefore = Req GET "/api-executions?project_id=$RETRY_PID&page=1&page_size=100" $null $TOKEN
$h1 = Check "다시보내기 본인(OP) 실행" (Req POST /api-executions/$RETRY_EXEC_ID/retry $null $TOKEN_OP)
$listAfter = Req GET "/api-executions?project_id=$RETRY_PID&page=1&page_size=100" $null $TOKEN
CheckEq "다시보내기 후 같은 api_execution_id 유지" $h1.data.api_execution_id $RETRY_EXEC_ID
CheckEq "다시보내기 후 retry_count=1"            $h1.data.retry_count 1
CheckEq "다시보내기 후에도 status=50(여전히 무응답)" $h1.data.status 50
CheckEq "다시보내기 후에도 is_result_unknown=1(실패 종류 무관)" $h1.data.is_result_unknown 1
CheckEq "다시보내기로 새 이력 행이 생기지 않음"      $listAfter.data.total_count $listBefore.data.total_count
CheckEq "다시보내기 응답에도 idempotency_key 미노출" ($h1.data.PSObject.Properties.Name -contains "idempotency_key") $false

# --- 승인필요 API (재승인 없이 다시 보내기 — 원 승인자 유지 검증용) ---
$ra2 = Check "다시보내기 승인필요 API 생성" (Req POST /apis @{ project_id=$RETRY_PID; api_code="RETRY_APPR_$TS"; api_name="RetryApprAPI"; endpoint="/get-user"; is_required_approval=1 } $TOKEN)
$RAID_APPR = $ra2.data.api_id
Check "다시보내기 승인필요 API stage40" (Req PATCH /apis/$RAID_APPR @{ api_stage=40 } $TOKEN)

# -------------------------------------------------------
# Flow I: 승인 거친 실행이 연결 실패 → 다시 보내기 시 재승인 없이 원 승인자 유지
# -------------------------------------------------------
$i1 = Check "다시보내기용 승인대기 생성" (Req POST /apis/$RAID_APPR/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
$RETRY_APPR_EXEC_ID = $i1.data.api_execution_id
$i2 = Check "승인 APV (연결실패로 이어짐)" (Req POST /api-executions/$RETRY_APPR_EXEC_ID/approve $null $TOKEN_APV)
CheckEq "승인 후 연결실패 status=50"           $i2.data.status 50
CheckEq "승인 후 연결실패 is_result_unknown=1" $i2.data.is_result_unknown 1
$i3 = Check "원 요청자(OP) 다시 보내기 - 재승인 없이 진행" (Req POST /api-executions/$RETRY_APPR_EXEC_ID/retry $null $TOKEN_OP)
CheckEq "다시 보내기 후 원 승인자 유지" $i3.data.approve_user_name $i2.data.approve_user_name
CheckEq "다시 보내기 후 retry_count=1" $i3.data.retry_count 1

# -------------------------------------------------------
# Flow J: PENDING 상태는 다시 보내기 대상 아님 → 31009
# -------------------------------------------------------
$j1 = Check "다시보내기 대상 아닌 PENDING 생성" (Req POST /apis/$RAID_APPR/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
$PENDING_NO_RETRY_ID = $j1.data.api_execution_id
Check "PENDING 다시보내기 차단 #1" (Req POST /api-executions/$PENDING_NO_RETRY_ID/retry $null $TOKEN_OP) 31009
Check "PENDING 다시보내기 차단 #2" (Req POST /api-executions/$PENDING_NO_RETRY_ID/retry $null $TOKEN_OP) 31009
Check "PENDING 다시보내기 차단 #3" (Req POST /api-executions/$PENDING_NO_RETRY_ID/retry $null $TOKEN_OP) 31009

# -------------------------------------------------------
# Flow K: EDITABLE_GRID 저장(is_update_execution=1) 실행은 다시 보내기 대상 아님 → is_retryable=0, 31009
# -------------------------------------------------------
$egr = Check "다시보내기 EDITABLE_GRID API 생성" (Req POST /apis @{ project_id=$RETRY_PID; api_code="RETRY_EG_$TS"; api_name="RetryEgAPI"; endpoint="/get-user-list"; response_view_type=3; update_endpoint="/get-user" } $TOKEN)
$RAID_EG = $egr.data.api_id
Check "다시보내기 EDITABLE_GRID API stage40" (Req PATCH /apis/$RAID_EG @{ api_stage=40 } $TOKEN)
$k1 = Check "EDITABLE_GRID 저장 연결실패" (Req POST /apis/$RAID_EG/execute @{ request_json=@{ data=@(@{ user_id=1 }) }; is_update=1 } $TOKEN)
CheckEq "EDITABLE_GRID 저장 연결실패 is_result_unknown=1" $k1.data.is_result_unknown 1
CheckEq "EDITABLE_GRID 저장 실패는 is_retryable=0"        $k1.data.is_retryable 0
$EG_EXEC_ID = $k1.data.api_execution_id
Check "EDITABLE_GRID 저장 다시보내기 차단 #1" (Req POST /api-executions/$EG_EXEC_ID/retry $null $TOKEN) 31009
Check "EDITABLE_GRID 저장 다시보내기 차단 #2" (Req POST /api-executions/$EG_EXEC_ID/retry $null $TOKEN) 31009
Check "EDITABLE_GRID 저장 다시보내기 차단 #3" (Req POST /api-executions/$EG_EXEC_ID/retry $null $TOKEN) 31009

# -------------------------------------------------------
# Flow L: 비활성 API는 다시 보내기 불가 → 30003
# -------------------------------------------------------
$lia = Check "다시보내기 비활성화검증 API 생성" (Req POST /apis @{ project_id=$RETRY_PID; api_code="RETRY_INACTIVE_$TS"; api_name="RetryInactiveAPI"; endpoint="/get-user"; is_required_approval=0 } $TOKEN)
$RAID_INACTIVE = $lia.data.api_id
Check "다시보내기 비활성화검증 API stage40" (Req PATCH /apis/$RAID_INACTIVE @{ api_stage=40 } $TOKEN)
$l1 = Check "비활성화 대상 연결실패 실행" (Req POST /apis/$RAID_INACTIVE/execute @{ request_json=@{ user_id=1 } } $TOKEN)
$INACTIVE_EXEC_ID = $l1.data.api_execution_id
Check "다시보내기 대상 API 비활성화" (Req PATCH /apis/$RAID_INACTIVE @{ status=0 } $TOKEN)
Check "비활성 API 다시보내기 차단 #1" (Req POST /api-executions/$INACTIVE_EXEC_ID/retry $null $TOKEN) 30003
Check "비활성 API 다시보내기 차단 #2" (Req POST /api-executions/$INACTIVE_EXEC_ID/retry $null $TOKEN) 30003
Check "비활성 API 다시보내기 차단 #3" (Req POST /api-executions/$INACTIVE_EXEC_ID/retry $null $TOKEN) 30003

# ============================================================
# 13D. 즉시실행 PENDING 노출 레이스 컨디션 회귀 (지연 응답)
# ============================================================
# 배경: 즉시실행(is_immediate=1) 건은 과거엔 PENDING(10)으로 INSERT된 뒤 외부 호출 응답을 기다리는 동안에도
# 그 PENDING이 그대로 남아, 그 사이 승인 대기 목록에 노출되고 승인(중복 호출 위험)·반려·취소(외부에서는
# 처리됐는데 이력만 종결되는 불일치)가 끼어들 수 있었다. SP_CREATE_API_EXECUTION이 즉시실행 건을 처음부터
# APPROVED(20)로 INSERT하도록 고쳐 이 레이스를 구조적으로 제거했다 — 이 섹션은 test_game_server(CI 환경에는
# 기동되지 않음) 대신 응답을 일부러 지연시키는 자체 HttpListener로 그 창을 실제로 관측해 회귀를 막는다.
Section "13D. 즉시실행 PENDING 노출 레이스 컨디션 회귀 (지연 응답)"

$DELAY_PORT = 39177
$DELAY_MS   = 3000

$delayJob = Start-Job -ScriptBlock {
    param($port, $delayMs)
    try { Add-Type -AssemblyName System.Net.HttpListener -ErrorAction SilentlyContinue } catch {}
    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add("http://127.0.0.1:$port/")
    $listener.Start()
    Write-Output "READY"
    try {
        while ($true) {
            # GetContext()(블로킹 호출)는 요청이 없는 동안 Stop-Job의 정지 요청을 받을 틈을 주지 않아
            # Remove-Job -Force로 강제 종료될 때까지 수십~백수십 초가 걸린다 — GetContextAsync()를
            # 짧은 간격(200ms)으로 폴링해 매 반복 사이에 정지 요청이 끼어들 수 있는 지점을 만든다.
            $task = $listener.GetContextAsync()
            while (-not $task.Wait(200)) { }
            $context = $task.Result
            Write-Output "CALL_RECEIVED"
            Start-Sleep -Milliseconds $delayMs
            $buffer = [System.Text.Encoding]::UTF8.GetBytes('{"result":0,"data":{}}')
            $context.Response.ContentType = "application/json"
            $context.Response.ContentLength64 = $buffer.Length
            $context.Response.OutputStream.Write($buffer, 0, $buffer.Length)
            $context.Response.OutputStream.Close()
        }
    } finally {
        $listener.Stop()
        $listener.Close()
    }
} -ArgumentList $DELAY_PORT, $DELAY_MS

try {
    # 고정 시간 대기 대신 job이 실제로 $listener.Start()에 성공해 "READY"를 출력할 때까지 폴링한다 —
    # 고정 sleep이 리스너 기동보다 짧으면(느린 CI 러너 등) 첫 호출이 아직 열리지 않은 포트로 나가 즉시
    # 연결 거부로 실패하는 레이스가 있었다(2026-12-31 CI, Redis=true 매트릭스에서 Flow M #1 재현).
    $delayReady = $false
    $waitDeadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $waitDeadline) {
        if ((Receive-Job -Job $delayJob -Keep) -contains "READY") {
            $delayReady = $true
            break
        }
        if ($delayJob.State -ne "Running" -and $delayJob.State -ne "NotStarted") {
            break  # job이 Start() 단계에서 죽은 채 먼저 끝남 - 아래에서 오류 내용과 함께 실패 처리
        }
        Start-Sleep -Milliseconds 100
    }

    if (-not $delayReady) {
        $jobDetail = (Receive-Job -Job $delayJob -Keep -ErrorAction SilentlyContinue 2>&1 | Out-String)
        Write-Host "  [FAIL] 지연 응답 서버 준비 실패 - READY 미수신(30초 초과 또는 job 조기 종료), job state=$($delayJob.State)" -ForegroundColor Red
        Write-Host "    job 출력/오류: $jobDetail" -ForegroundColor Red
        $script:FAIL++
    }

    function Get-DelayCallCount {
        return (Receive-Job -Job $delayJob -Keep | Where-Object { $_ -eq "CALL_RECEIVED" }).Count
    }

    $dp = Check "지연응답 테스트 프로젝트 생성" (Req POST /projects @{ company_id=2; project_code="DELAYRACE_$TS"; project_name="DelayRaceProject"; api_base_url="http://127.0.0.1:$DELAY_PORT" } $TOKEN)
    $DELAY_PID = $dp.data.project_id
    Check "역할 부여 - dev@delayrace" (Req POST /user-roles @{ user_id=2; project_id=$DELAY_PID; role_code=20 } $TOKEN)
    Check "역할 부여 - apv@delayrace" (Req POST /user-roles @{ user_id=3; project_id=$DELAY_PID; role_code=30 } $TOKEN)
    Check "역할 부여 - op@delayrace"  (Req POST /user-roles @{ user_id=4; project_id=$DELAY_PID; role_code=40 } $TOKEN)

    $dia = Check "지연응답 즉시실행 API 생성" (Req POST /apis @{ project_id=$DELAY_PID; api_code="DELAY_IMMED_$TS"; api_name="DelayImmedAPI"; endpoint="/get-user"; is_required_approval=0 } $TOKEN)
    $DAID_IMMED = $dia.data.api_id
    Check "지연응답 즉시실행 API stage40" (Req PATCH /apis/$DAID_IMMED @{ api_stage=40 } $TOKEN)

    $dpa = Check "지연응답 승인필요 API 생성" (Req POST /apis @{ project_id=$DELAY_PID; api_code="DELAY_APPR_$TS"; api_name="DelayApprAPI"; endpoint="/get-user"; is_required_approval=1 } $TOKEN)
    $DAID_APPR = $dpa.data.api_id
    Check "지연응답 승인필요 API stage40" (Req PATCH /apis/$DAID_APPR @{ api_stage=40 } $TOKEN)

    Add-Type -AssemblyName System.Net.Http
    $httpClient = New-Object System.Net.Http.HttpClient
    $httpClient.Timeout = [TimeSpan]::FromSeconds(30)

    # -------------------------------------------------------
    # Flow M: 즉시실행 — 외부 응답 대기 중에는 승인 대기 목록에 노출되지 않고, 승인/반려/취소가 전부 31009,
    # 외부 호출은 정확히 1회만 발생한다
    # -------------------------------------------------------
    for ($n = 1; $n -le 3; $n++) {
        $callsBefore = Get-DelayCallCount

        $reqBody = @{ request_json = @{ user_id = 1 } } | ConvertTo-Json -Depth 10
        $content = New-Object System.Net.Http.StringContent($reqBody, [System.Text.Encoding]::UTF8, "application/json")
        $httpReq = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, "$BASE/apis/$DAID_IMMED/execute")
        $httpReq.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", $TOKEN_OP)
        $httpReq.Content = $content
        $execTask = $httpClient.SendAsync($httpReq)

        Start-Sleep -Milliseconds 1000  # 3000ms 지연 중 1000ms 시점 = 확실히 대기 중

        $pendingMidFlight = Req GET "/api-executions/pending?project_id=$DELAY_PID&page=1&page_size=20" $null $TOKEN
        CheckEq "Flow M #$n - 대기 중 PENDING 목록 미노출" $pendingMidFlight.data.total_count 0

        $listMidFlight = Req GET "/api-executions?project_id=$DELAY_PID&page=1&page_size=20&api_id=$DAID_IMMED" $null $TOKEN
        $midRow = $listMidFlight.data.items | Sort-Object api_execution_id -Descending | Select-Object -First 1
        CheckEq "Flow M #$n - 대기 중 status=20(승인 전 즉시실행)" $midRow.status 20

        Check "Flow M #$n - 대기 중 승인 시도 차단" (Req POST "/api-executions/$($midRow.api_execution_id)/approve" $null $TOKEN) 31009
        Check "Flow M #$n - 대기 중 반려 시도 차단" (Req POST "/api-executions/$($midRow.api_execution_id)/reject" @{ reject_reason="테스트" } $TOKEN) 31009
        Check "Flow M #$n - 대기 중 취소 시도 차단" (Req POST "/api-executions/$($midRow.api_execution_id)/cancel" @{ reject_reason="테스트" } $TOKEN_OP) 31009

        $execResponseMsg = $execTask.Result
        $execBody = $execResponseMsg.Content.ReadAsStringAsync().Result | ConvertFrom-Json
        CheckEq "Flow M #$n - 응답 result=0"        $execBody.result 0
        CheckEq "Flow M #$n - 응답 최종 status=40"  $execBody.data.status 40

        $callsAfter = Get-DelayCallCount
        CheckEq "Flow M #$n - 외부 호출 정확히 1회" ($callsAfter - $callsBefore) 1
    }

    # -------------------------------------------------------
    # Flow N: 승인필요 — OPERATOR 요청은 여전히 PENDING(10)으로 생성되고, 승인 시 외부 호출은 정확히 1회
    # -------------------------------------------------------
    for ($n = 1; $n -le 3; $n++) {
        $callsBefore = Get-DelayCallCount

        $created = Check "Flow N #$n - 승인필요 PENDING 생성" (Req POST /apis/$DAID_APPR/execute @{ request_json=@{ user_id=1 } } $TOKEN_OP)
        CheckEq "Flow N #$n - 생성 직후 status=10(PENDING)" $created.data.status 10

        $approved = Check "Flow N #$n - 승인" (Req POST "/api-executions/$($created.data.api_execution_id)/approve" $null $TOKEN)
        CheckEq "Flow N #$n - 승인 후 status=40" $approved.data.status 40

        $callsAfter = Get-DelayCallCount
        CheckEq "Flow N #$n - 승인으로 인한 외부 호출 정확히 1회" ($callsAfter - $callsBefore) 1
    }
} finally {
    Stop-Job -Job $delayJob -ErrorAction SilentlyContinue | Out-Null
    Remove-Job -Job $delayJob -Force -ErrorAction SilentlyContinue | Out-Null
}

# ============================================================
# 14. AUDIT LOG
# ============================================================
Section "14. AUDIT LOG"

# fire-and-forget 로그가 DB에 반영될 시간 확보
Start-Sleep -Seconds 1

# 목록 조회 - SA (전체)
$la = Check "로그 목록 SA #1"  (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN)
      Check "로그 목록 SA #2"  (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN)
      Check "로그 목록 SA #3"  (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN)
$LOG_ID = $la.data.items[0].log_audit_id

# 목록 조회 - DEV / APV (본인 회사 스코핑)
Check "로그 목록 DEV #1" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_DEV)
Check "로그 목록 DEV #2" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_DEV)
Check "로그 목록 DEV #3" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_DEV)
Check "로그 목록 APV #1" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_APV)
Check "로그 목록 APV #2" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_APV)
Check "로그 목록 APV #3" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_APV)

# OPERATOR 접근 차단
Check "로그 목록 OP 차단 #1" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_OP) 20001
Check "로그 목록 OP 차단 #2" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_OP) 20001
Check "로그 목록 OP 차단 #3" (Req GET "/log-audits?page=1&page_size=20" $null $TOKEN_OP) 20001

# 필터 - table_name
Check "로그 목록 테이블필터 #1" (Req GET "/log-audits?page=1&page_size=20&table_name=company" $null $TOKEN)
Check "로그 목록 테이블필터 #2" (Req GET "/log-audits?page=1&page_size=20&table_name=user"    $null $TOKEN)
Check "로그 목록 테이블필터 #3" (Req GET "/log-audits?page=1&page_size=20&table_name=project"  $null $TOKEN)

# 필터 - action_type (10=CREATE, 20=UPDATE, 30=STATUS_CHANGE)
Check "로그 목록 CREATE필터  #1" (Req GET "/log-audits?page=1&page_size=20&action_type=10" $null $TOKEN)
Check "로그 목록 UPDATE필터  #2" (Req GET "/log-audits?page=1&page_size=20&action_type=20" $null $TOKEN)
Check "로그 목록 STATUS필터  #3" (Req GET "/log-audits?page=1&page_size=20&action_type=30" $null $TOKEN)

# 페이지네이션 오류
Check "로그 목록 page_size 오류 #1" (Req GET "/log-audits?page=1&page_size=10"  $null $TOKEN) 30003
Check "로그 목록 page_size 오류 #2" (Req GET "/log-audits?page=1&page_size=99"  $null $TOKEN) 30003
Check "로그 목록 page 누락 #3"      (Req GET "/log-audits?page_size=20"         $null $TOKEN) 30001

# 단건 조회 - SA
Check "로그 단건 SA #1" (Req GET /log-audits/$LOG_ID $null $TOKEN)
Check "로그 단건 SA #2" (Req GET /log-audits/$LOG_ID $null $TOKEN)
Check "로그 단건 SA #3" (Req GET /log-audits/$LOG_ID $null $TOKEN)

# 없는 ID → 31010
Check "로그 단건 없는 ID #1" (Req GET /log-audits/99991 $null $TOKEN) 31010
Check "로그 단건 없는 ID #2" (Req GET /log-audits/99992 $null $TOKEN) 31010
Check "로그 단건 없는 ID #3" (Req GET /log-audits/99993 $null $TOKEN) 31010

# OPERATOR 단건 차단
Check "로그 단건 OP 차단 #1" (Req GET /log-audits/$LOG_ID $null $TOKEN_OP) 20001
Check "로그 단건 OP 차단 #2" (Req GET /log-audits/$LOG_ID $null $TOKEN_OP) 20001
Check "로그 단건 OP 차단 #3" (Req GET /log-audits/$LOG_ID $null $TOKEN_OP) 20001

# ============================================================
# 14A. AUDIT LOG 프로젝트 스코핑 검증
# ============================================================
# project_id가 있는 로그(company/user 제외)는 대상 프로젝트에 role_code<=30(SA/DEV/APV)으로
# 실제 배정되어 있으면 조회 가능(2026-08-02 log_audit DB 분리 작업 중 완화 — 세션 role_code와
# 정확히 일치할 필요는 없음). 13A에서 만든 스코프 사용자 재사용:
# apv=A에서만 실제 APPROVER(30)·B에는 role 자체가 없어 B는 여전히 차단.
# exec=A에서 실제 DEVELOPER(20)·B에서 실제 APPROVER(30) — 세션 role_code는 MIN(20,30)=20(DEVELOPER)로
# 고정되지만, B에 role_code<=30(APPROVER=30)로 실제 배정돼 있으므로 B도 조회 가능(구 로직에서는 세션
# role_code(20)와 B의 실제 role_code(30)가 달라 차단됐던 케이스 — 완화 후 정상 동작으로 전환).
Section "14A. AUDIT LOG 프로젝트 스코핑 검증"

$laApvA = Req GET "/log-audits?project_id=$SCOPE_PID_A&table_name=api&page=1&page_size=20" $null $TOKEN_SCOPE_APV
if ($laApvA.data.total_count -lt 1) { $script:FAIL++; Write-Host "  [FAIL] 감사로그 목록 apv 본인프로젝트(A) 조회 실패 (total_count=$($laApvA.data.total_count))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] 감사로그 목록 apv 본인프로젝트(A) 조회 확인 (total_count=$($laApvA.data.total_count))" -ForegroundColor Green }

$laApvB = Req GET "/log-audits?project_id=$SCOPE_PID_B&table_name=api&page=1&page_size=20" $null $TOKEN_SCOPE_APV
if ($laApvB.data.total_count -ne 0) { $script:FAIL++; Write-Host "  [FAIL] 감사로그 목록 apv 교차프로젝트(B) 노출됨 (role 없는데 total_count=$($laApvB.data.total_count))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] 감사로그 목록 apv 교차프로젝트(B) 제외 확인" -ForegroundColor Green }

$laExecA = Req GET "/log-audits?project_id=$SCOPE_PID_A&table_name=api&page=1&page_size=20" $null $TOKEN_SCOPE_EXEC
if ($laExecA.data.total_count -lt 1) { $script:FAIL++; Write-Host "  [FAIL] 감사로그 목록 exec 본인프로젝트(A) 조회 실패 (total_count=$($laExecA.data.total_count))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] 감사로그 목록 exec 본인프로젝트(A) 조회 확인 (total_count=$($laExecA.data.total_count))" -ForegroundColor Green }

$laExecB = Req GET "/log-audits?project_id=$SCOPE_PID_B&table_name=api&page=1&page_size=20" $null $TOKEN_SCOPE_EXEC
if ($laExecB.data.total_count -lt 1) { $script:FAIL++; Write-Host "  [FAIL] 감사로그 목록 exec 교차프로젝트(B) 조회 실패 (세션 DEVELOPER, B는 실제 APPROVER(30)로 배정돼 있어 조회 가능해야 함, total_count=$($laExecB.data.total_count))" -ForegroundColor Red } else { $script:PASS++; Write-Host "  [PASS] 감사로그 목록 exec 교차프로젝트(B) 조회 확인 (role_code<=30 실제 배정 기준, total_count=$($laExecB.data.total_count))" -ForegroundColor Green }

$laListA = Req GET "/log-audits?project_id=$SCOPE_PID_A&table_name=api&target_id=$EA_STG20_A&page=1&page_size=20" $null $TOKEN
$LOG_A_ID = $laListA.data.items[0].log_audit_id
Check "감사로그 단건 - 본인프로젝트(A) 정상 #1" (Req GET /log-audits/$LOG_A_ID $null $TOKEN_SCOPE_APV)
Check "감사로그 단건 - 본인프로젝트(A) 정상 #2" (Req GET /log-audits/$LOG_A_ID $null $TOKEN_SCOPE_APV)
Check "감사로그 단건 - 본인프로젝트(A) 정상 #3" (Req GET /log-audits/$LOG_A_ID $null $TOKEN_SCOPE_APV)

$laListB = Req GET "/log-audits?project_id=$SCOPE_PID_B&table_name=api&target_id=$EA_STG20_B&page=1&page_size=20" $null $TOKEN
$LOG_B_ID = $laListB.data.items[0].log_audit_id
Check "감사로그 단건 - 교차프로젝트(B) 차단 #1" (Req GET /log-audits/$LOG_B_ID $null $TOKEN_SCOPE_APV) 31010
Check "감사로그 단건 - 교차프로젝트(B) 차단 #2" (Req GET /log-audits/$LOG_B_ID $null $TOKEN_SCOPE_APV) 31010
Check "감사로그 단건 - 교차프로젝트(B) 차단 #3" (Req GET /log-audits/$LOG_B_ID $null $TOKEN_SCOPE_APV) 31010

Check "감사로그 단건 - SUPER_ADMIN B 정상 #1" (Req GET /log-audits/$LOG_B_ID $null $TOKEN)
Check "감사로그 단건 - SUPER_ADMIN B 정상 #2" (Req GET /log-audits/$LOG_B_ID $null $TOKEN)
Check "감사로그 단건 - SUPER_ADMIN B 정상 #3" (Req GET /log-audits/$LOG_B_ID $null $TOKEN)

if ($SkipRagTests) {
  Write-Host ""
  Write-Host "  (SkipRagTests — 14B/14C/14D DOC SEARCH/API SEARCH/LOG AUDIT SEARCH 섹션 스킵: RAG_ENABLED=false 환경)" -ForegroundColor Yellow
} else {
# ============================================================
# 14B. DOC SEARCH (rag_server 연동 — rag_server(3200) 기동 + server RAG_ENABLED=true 전제)
# ============================================================
Section "14B. DOC SEARCH"

Check "문서 검색 성공 #1" (Req GET "/doc-search?q=password" $null $TOKEN)
Check "문서 검색 성공 #2" (Req GET "/doc-search?q=password" $null $TOKEN)
Check "문서 검색 성공 #3" (Req GET "/doc-search?q=password" $null $TOKEN)

Check "문서 검색 - q 누락 #1" (Req GET "/doc-search" $null $TOKEN) 30001
Check "문서 검색 - q 누락 #2" (Req GET "/doc-search" $null $TOKEN) 30001
Check "문서 검색 - q 누락 #3" (Req GET "/doc-search" $null $TOKEN) 30001

Check "문서 검색 - top_k 범위 초과 #1" (Req GET "/doc-search?q=password&top_k=21"  $null $TOKEN) 30003
Check "문서 검색 - top_k 범위 초과 #2" (Req GET "/doc-search?q=password&top_k=0"   $null $TOKEN) 30003
Check "문서 검색 - top_k 형식 오류 #3"  (Req GET "/doc-search?q=password&top_k=abc" $null $TOKEN) 30003

Check "문서 검색 - 인증 없음 #1" (Req GET "/doc-search?q=password" $null $null) 10004
Check "문서 검색 - 인증 없음 #2" (Req GET "/doc-search?q=password" $null $null) 10004
Check "문서 검색 - 인증 없음 #3" (Req GET "/doc-search?q=password" $null $null) 10004

# ============================================================
# 14C. API SEARCH (rag_server 연동 — rag_server(3200) 기동 + server RAG_ENABLED=true 전제)
# ============================================================
# GET /api-search는 project_id로 강제 스코핑된다(다른 프로젝트 종속 화면과 동일 원칙, SUPER_ADMIN도
# 예외 없음 — client의 헤더 선택 프로젝트를 그대로 실어보내는 것과 동일하게 검증). 13A에서 만든
# 스코프 프로젝트/사용자/API를 그대로 재사용한다:
#   project A: EA_STG20_A(stage20) / EA_APPR_A(stage40으로 승급됨)
#   project B: EA_STG20_B(stage20) / EA_APPR_B(stage40으로 승급됨)
#   apv: A에서 APPROVER(30), B에는 role 자체가 없음 — "project_id를 B로 지정해도 접근권한이 없으면
#        빈 결과"(강제 스코핑이 곧 인가 우회를 의미하지 않음)를 검증하기 좋은 사용자.
#   op:  A/B 둘 다 OPERATOR(40) — "역할×스테이지 스코핑"(role_code<=api_stage)을 검증하기 좋은 사용자.
#   exec: A에서 DEVELOPER(20) — stage20 API도 보여야 함(20<=20).
# 아웃박스 워커(기본 API_INDEX_SYNC_INTERVAL_MS=15초)가 13A에서 생성된 API를 gm_apis에 반영할
# 시간을 확보한다(위 13A~14B 구간에서 이미 수십 건의 요청이 오가 대개는 자연히 지나있지만, 스크립트
# 단독 재실행 등 타이밍이 어긋나는 경우까지 대비해 명시적으로 대기한다).
Section "14C. API SEARCH"

Start-Sleep -Seconds 20

# --- 스모크: 형식 검증 ---
Check "API 검색 성공 #1" (Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN)
Check "API 검색 성공 #2" (Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN)
Check "API 검색 성공 #3" (Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN)

Check "API 검색 - q 누락 #1" (Req GET "/api-search?project_id=$SCOPE_PID_A" $null $TOKEN) 30001
Check "API 검색 - q 누락 #2" (Req GET "/api-search?project_id=$SCOPE_PID_A" $null $TOKEN) 30001
Check "API 검색 - q 누락 #3" (Req GET "/api-search?project_id=$SCOPE_PID_A" $null $TOKEN) 30001

Check "API 검색 - project_id 누락 #1" (Req GET "/api-search?q=test" $null $TOKEN) 30001
Check "API 검색 - project_id 누락 #2" (Req GET "/api-search?q=test" $null $TOKEN) 30001
Check "API 검색 - project_id 누락 #3" (Req GET "/api-search?q=test" $null $TOKEN) 30001

Check "API 검색 - top_k 범위 초과 #1" (Req GET "/api-search?q=test&project_id=$SCOPE_PID_A&top_k=21"  $null $TOKEN) 30003
Check "API 검색 - top_k 범위 초과 #2" (Req GET "/api-search?q=test&project_id=$SCOPE_PID_A&top_k=0"   $null $TOKEN) 30003
Check "API 검색 - top_k 형식 오류 #3"  (Req GET "/api-search?q=test&project_id=$SCOPE_PID_A&top_k=abc" $null $TOKEN) 30003

Check "API 검색 - 인증 없음 #1" (Req GET "/api-search?q=test&project_id=$SCOPE_PID_A" $null $null) 10004
Check "API 검색 - 인증 없음 #2" (Req GET "/api-search?q=test&project_id=$SCOPE_PID_A" $null $null) 10004
Check "API 검색 - 인증 없음 #3" (Req GET "/api-search?q=test&project_id=$SCOPE_PID_A" $null $null) 10004

# --- 프로젝트 강제 스코핑: apv는 B에 role 자체가 없음 → project_id=B로 검색해도 빈 결과, A는 정상 ---
$APV_CODE_A = "SCOPE_APPR_A_$TS"
$APV_CODE_B = "SCOPE_APPR_B_$TS"
$searchApvA = Req GET "/api-search?q=ScopeApprA&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_APV
CheckSearchContains "API 검색 - apv 본인프로젝트(A) 정상 #1" $searchApvA $APV_CODE_A $true
$searchApvA2 = Req GET "/api-search?q=ScopeApprA&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_APV
CheckSearchContains "API 검색 - apv 본인프로젝트(A) 정상 #2" $searchApvA2 $APV_CODE_A $true
$searchApvA3 = Req GET "/api-search?q=ScopeApprA&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_APV
CheckSearchContains "API 검색 - apv 본인프로젝트(A) 정상 #3" $searchApvA3 $APV_CODE_A $true

$searchApvB = Req GET "/api-search?q=ScopeApprB&project_id=$SCOPE_PID_B&top_k=20" $null $TOKEN_SCOPE_APV
CheckSearchContains "API 검색 - apv 무권한프로젝트(B) 빈결과 #1" $searchApvB $APV_CODE_B $false
$searchApvB2 = Req GET "/api-search?q=ScopeApprB&project_id=$SCOPE_PID_B&top_k=20" $null $TOKEN_SCOPE_APV
CheckSearchContains "API 검색 - apv 무권한프로젝트(B) 빈결과 #2" $searchApvB2 $APV_CODE_B $false
$searchApvB3 = Req GET "/api-search?q=ScopeApprB&project_id=$SCOPE_PID_B&top_k=20" $null $TOKEN_SCOPE_APV
CheckSearchContains "API 검색 - apv 무권한프로젝트(B) 빈결과 #3" $searchApvB3 $APV_CODE_B $false

$searchSaB = Req GET "/api-search?q=ScopeApprB&project_id=$SCOPE_PID_B&top_k=20" $null $TOKEN
CheckSearchContains "API 검색 - SUPER_ADMIN B 정상 #1" $searchSaB $APV_CODE_B $true
$searchSaB2 = Req GET "/api-search?q=ScopeApprB&project_id=$SCOPE_PID_B&top_k=20" $null $TOKEN
CheckSearchContains "API 검색 - SUPER_ADMIN B 정상 #2" $searchSaB2 $APV_CODE_B $true
$searchSaB3 = Req GET "/api-search?q=ScopeApprB&project_id=$SCOPE_PID_B&top_k=20" $null $TOKEN
CheckSearchContains "API 검색 - SUPER_ADMIN B 정상 #3" $searchSaB3 $APV_CODE_B $true

# --- 역할×스테이지 스코핑(모두 project A 안에서 검증): op는 OPERATOR(40)라 role_code<=api_stage로 stage20은 걸러져야 함 ---
$OP_CODE_STG20_A = "SCOPE_STG20_A_$TS"
$searchOpStg20 = Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_OP
CheckSearchContains "API 검색 - OPERATOR stage20 제외 #1" $searchOpStg20 $OP_CODE_STG20_A $false
$searchOpStg20_2 = Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_OP
CheckSearchContains "API 검색 - OPERATOR stage20 제외 #2" $searchOpStg20_2 $OP_CODE_STG20_A $false
$searchOpStg20_3 = Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_OP
CheckSearchContains "API 검색 - OPERATOR stage20 제외 #3" $searchOpStg20_3 $OP_CODE_STG20_A $false

$searchOpStg40 = Req GET "/api-search?q=ScopeApprA&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_OP
CheckSearchContains "API 검색 - OPERATOR stage40 정상 #1" $searchOpStg40 $APV_CODE_A $true
$searchOpStg40_2 = Req GET "/api-search?q=ScopeApprA&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_OP
CheckSearchContains "API 검색 - OPERATOR stage40 정상 #2" $searchOpStg40_2 $APV_CODE_A $true
$searchOpStg40_3 = Req GET "/api-search?q=ScopeApprA&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_OP
CheckSearchContains "API 검색 - OPERATOR stage40 정상 #3" $searchOpStg40_3 $APV_CODE_A $true

# exec는 A에서 DEVELOPER(20)이라 stage20도 보여야 함(20<=20) — OPERATOR와 대비되는 회귀 포인트
$searchExecStg20 = Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckSearchContains "API 검색 - DEVELOPER stage20 정상 #1" $searchExecStg20 $OP_CODE_STG20_A $true
$searchExecStg20_2 = Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckSearchContains "API 검색 - DEVELOPER stage20 정상 #2" $searchExecStg20_2 $OP_CODE_STG20_A $true
$searchExecStg20_3 = Req GET "/api-search?q=ScopeStage20A&project_id=$SCOPE_PID_A&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckSearchContains "API 검색 - DEVELOPER stage20 정상 #3" $searchExecStg20_3 $OP_CODE_STG20_A $true

# ============================================================
# 14D. LOG AUDIT SEARCH (rag_server 연동 — rag_server(3200) 기동 + server RAG_ENABLED=true 전제)
# ============================================================
# GET /log-audit-search는 GET /log-audits와 동일하게 SA/DEV/APV만 호출 가능(OPERATOR는 20001).
# project_id 파라미터가 없다(api-search와 달리 단일 프로젝트로 강제 스코핑하지 않음) — 호출자가
# role_code<=30으로 실제 배정된 프로젝트 전체(logAudit.service.ts resolveAllowedProjectIds()와
# 동일 규칙)가 한 번에 검색 대상이 된다. 14A에서 만든 LOG_A_ID/LOG_B_ID(각각 project A/B의 API
# 생성 로그, 13A에서 쓴 api_code 문자열 "SCOPE_STG20_A/B_$TS"가 diff 문장에 그대로 포함됨)를
# 재사용해 스코핑을 검증한다.
#   apv: A에서만 APPROVER(30), B에는 role 자체가 없음 → A 로그만 검색됨.
#   exec: A에서 DEVELOPER(20)·B에서 APPROVER(30) — 둘 다 role_code<=30 실제 배정이라 A/B 모두 검색됨.
#   sa: 전체.
#   op: 라우트 자체가 SA/DEV/APV 전용이라 무조건 20001.
# log_audit_index_sync_queue는 FIFO(sync_id 오름차순)+고정 배치(기본 20건/15초)라, 스크립트가 짧은
# 시간에 발생시키는 전체 로그량(회사/프로젝트/유저/코드그룹/API 등 1~13 섹션 전체)에 따라 14A 시점 로그가
# 큐에서 처리되기까지 걸리는 시간이 크게 달라진다 — 고정 Start-Sleep으로는 재실행마다 필요 시간이
# 달라 신뢰할 수 없음을 라이브로 확인했다(실측: 총 로그 약 150건에서 고정 20초로는 부족, 완전히
# 소진되기까지 최대 ~130초 소요). 그래서 고정 대기 대신 SA 토큰으로 실제 검색 가능해질 때까지 폴링한다.
Section "14D. LOG AUDIT SEARCH"

# api_id(EA_STG20_A/B)가 아니라 실제 api_code 문자열을 질의어로 써야 diff 문장("생성: api_code=...")에
# 리터럴로 매치된다 — 13A에서 생성 시 사용한 코드 그대로.
$LOG_SEARCH_CODE_A = "SCOPE_STG20_A_$TS"
$LOG_SEARCH_CODE_B = "SCOPE_STG20_B_$TS"

# --- 아웃박스 동기화 완료 대기(폴링, 최대 200초) ---
$logSyncAttempt = 0
$logSyncA = $false
$logSyncB = $false
while ($logSyncAttempt -lt 40 -and (-not $logSyncA -or -not $logSyncB)) {
  Start-Sleep -Seconds 5
  $logSyncAttempt++
  if (-not $logSyncA) {
    $probeA = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20" $null $TOKEN
    $logSyncA = [bool]($probeA.data | Where-Object { $_.log_audit_id -eq $LOG_A_ID })
  }
  if (-not $logSyncB) {
    $probeB = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN
    $logSyncB = [bool]($probeB.data | Where-Object { $_.log_audit_id -eq $LOG_B_ID })
  }
}
if ($logSyncA -and $logSyncB) { Write-Host "  [INFO] gm_logs 아웃박스 동기화 확인됨 (대기 $($logSyncAttempt * 5)초)" -ForegroundColor Gray }
else { Write-Host "  [WARN] gm_logs 아웃박스 동기화가 200초 내에 끝나지 않음 - 이후 검증이 실패할 수 있음" -ForegroundColor Yellow }

# --- 스모크: 형식 검증 ---
Check "감사로그 검색 성공 #1" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $TOKEN)
Check "감사로그 검색 성공 #2" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $TOKEN)
Check "감사로그 검색 성공 #3" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $TOKEN)

Check "감사로그 검색 - q 누락 #1" (Req GET "/log-audit-search" $null $TOKEN) 30001
Check "감사로그 검색 - q 누락 #2" (Req GET "/log-audit-search" $null $TOKEN) 30001
Check "감사로그 검색 - q 누락 #3" (Req GET "/log-audit-search" $null $TOKEN) 30001

Check "감사로그 검색 - top_k 범위 초과 #1" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=21"  $null $TOKEN) 30003
Check "감사로그 검색 - top_k 범위 초과 #2" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=0"   $null $TOKEN) 30003
Check "감사로그 검색 - top_k 형식 오류 #3"  (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=abc" $null $TOKEN) 30003

Check "감사로그 검색 - 인증 없음 #1" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $null) 10004
Check "감사로그 검색 - 인증 없음 #2" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $null) 10004
Check "감사로그 검색 - 인증 없음 #3" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $null) 10004

# --- 역할 제한: OPERATOR는 라우트 자체에서 차단 ---
Check "감사로그 검색 - OPERATOR 차단 #1" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $TOKEN_SCOPE_OP) 20001
Check "감사로그 검색 - OPERATOR 차단 #2" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $TOKEN_SCOPE_OP) 20001
Check "감사로그 검색 - OPERATOR 차단 #3" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A" $null $TOKEN_SCOPE_OP) 20001

# --- 프로젝트 스코핑: apv는 B에 role 자체가 없음 → B 로그 검색 시 빈결과, A는 정상 ---
$logSearchApvA = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv 본인프로젝트(A) 정상 #1" $logSearchApvA $LOG_A_ID $true
$logSearchApvA2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv 본인프로젝트(A) 정상 #2" $logSearchApvA2 $LOG_A_ID $true
$logSearchApvA3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv 본인프로젝트(A) 정상 #3" $logSearchApvA3 $LOG_A_ID $true

$logSearchApvB = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv 무권한프로젝트(B) 빈결과 #1" $logSearchApvB $LOG_B_ID $false
$logSearchApvB2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv 무권한프로젝트(B) 빈결과 #2" $logSearchApvB2 $LOG_B_ID $false
$logSearchApvB3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv 무권한프로젝트(B) 빈결과 #3" $logSearchApvB3 $LOG_B_ID $false

# --- exec는 A(DEVELOPER)·B(APPROVER) 둘 다 role_code<=30 실제 배정 → 세션 role_code(MIN=20)와 무관하게 A/B 모두 검색됨 ---
$logSearchExecA = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckLogSearchContains "감사로그 검색 - exec 본인프로젝트(A) 정상 #1" $logSearchExecA $LOG_A_ID $true
$logSearchExecA2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckLogSearchContains "감사로그 검색 - exec 본인프로젝트(A) 정상 #2" $logSearchExecA2 $LOG_A_ID $true
$logSearchExecA3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckLogSearchContains "감사로그 검색 - exec 본인프로젝트(A) 정상 #3" $logSearchExecA3 $LOG_A_ID $true

$logSearchExecB = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckLogSearchContains "감사로그 검색 - exec 교차프로젝트(B) 정상 #1" $logSearchExecB $LOG_B_ID $true
$logSearchExecB2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckLogSearchContains "감사로그 검색 - exec 교차프로젝트(B) 정상 #2" $logSearchExecB2 $LOG_B_ID $true
$logSearchExecB3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN_SCOPE_EXEC
CheckLogSearchContains "감사로그 검색 - exec 교차프로젝트(B) 정상 #3" $logSearchExecB3 $LOG_B_ID $true

# SUPER_ADMIN(scope=null)은 필터가 전혀 없어 이 프로젝트 전체 테스트 이력이 누적된 코퍼스(수십 번의
# 재실행으로 쌓인 "ScopeStage20B" 유사 템플릿 수백 건 포함) 전체를 상대로 경쟁한다 — apv/exec의 필터링된
# 검색(대상 프로젝트로 후보군이 좁혀짐)보다 이 특정 항목이 top-20 밖으로 밀릴 가능성이 실측으로 더 높음을
# 확인했다(스코핑 로직 버그 아님 — apv 무권한(B) 빈결과·exec 교차프로젝트(B) 정상이 이미 스코핑 자체를
# 검증함). 그래서 SUPER_ADMIN 케이스는 "특정 항목이 top-20에 반드시 잡힌다"가 아니라 "차단되지 않고
# 정상 응답한다"만 검증한다.
Check "감사로그 검색 - SUPER_ADMIN B 정상 #1" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN)
Check "감사로그 검색 - SUPER_ADMIN B 정상 #2" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN)
Check "감사로그 검색 - SUPER_ADMIN B 정상 #3" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20" $null $TOKEN)

# --- project_id/company_id(헤더 선택 좁히기) 형식 검증 — parsePositiveInt, apiSearch.controller.ts와 동일 규칙 ---
Check "감사로그 검색 - project_id 형식 오류 #1" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&project_id=abc" $null $TOKEN) 30002
Check "감사로그 검색 - project_id 형식 오류 #2" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&project_id=0"   $null $TOKEN) 30002
Check "감사로그 검색 - project_id 형식 오류 #3" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&project_id=-1"  $null $TOKEN) 30002
Check "감사로그 검색 - company_id 형식 오류 #1" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&company_id=abc" $null $TOKEN) 30002
Check "감사로그 검색 - company_id 형식 오류 #2" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&company_id=0"   $null $TOKEN) 30002
Check "감사로그 검색 - company_id 형식 오류 #3" (Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&company_id=-1"  $null $TOKEN) 30002

# --- project_id 좁히기: SUPER_ADMIN(scope=null)이라도 project_id=A로 좁히면 B는 결과에서 제외돼야 함 ---
# (좁히기가 스코프를 "넓히지" 못한다는 서술과 별개로, "정확히 좁힌다"는 걸 SA 무제한 스코프에서 검증 —
# apv/exec 케이스는 이미 권한 스코프 자체를 검증하므로 여기서는 narrow 파라미터의 AND 결합만 확인한다.)
$logSearchNarrowA = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_A" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - project_id 좁히기(A) B 제외 #1" $logSearchNarrowA $LOG_B_ID $false
$logSearchNarrowA2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_A" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - project_id 좁히기(A) B 제외 #2" $logSearchNarrowA2 $LOG_B_ID $false
$logSearchNarrowA3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_A" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - project_id 좁히기(A) B 제외 #3" $logSearchNarrowA3 $LOG_B_ID $false

$logSearchNarrowB = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_B" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - project_id 좁히기(B) B 포함 #1" $logSearchNarrowB $LOG_B_ID $true
$logSearchNarrowB2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_B" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - project_id 좁히기(B) B 포함 #2" $logSearchNarrowB2 $LOG_B_ID $true
$logSearchNarrowB3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_B" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - project_id 좁히기(B) B 포함 #3" $logSearchNarrowB3 $LOG_B_ID $true

# --- project_id 좁히기가 권한을 넓히지 못함: apv는 B에 role 자체가 없으므로 project_id=B로 좁혀도 여전히 빈 결과 ---
$logSearchApvNarrowB = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_B" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv project_id좁히기로도 무권한(B) 빈결과 #1" $logSearchApvNarrowB $LOG_B_ID $false
$logSearchApvNarrowB2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_B" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv project_id좁히기로도 무권한(B) 빈결과 #2" $logSearchApvNarrowB2 $LOG_B_ID $false
$logSearchApvNarrowB3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_B&top_k=20&project_id=$SCOPE_PID_B" $null $TOKEN_SCOPE_APV
CheckLogSearchContains "감사로그 검색 - apv project_id좁히기로도 무권한(B) 빈결과 #3" $logSearchApvNarrowB3 $LOG_B_ID $false

# --- company_id 좁히기: A/B 둘 다 $CID 소속이라 company_id=$CID로 좁혀도 둘 다 그대로 검색됨(project_id보다 넓은 조건) ---
$logSearchNarrowCompany = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20&company_id=$CID" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - company_id 좁히기(CID) A 포함 #1" $logSearchNarrowCompany $LOG_A_ID $true
$logSearchNarrowCompany2 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20&company_id=$CID" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - company_id 좁히기(CID) A 포함 #2" $logSearchNarrowCompany2 $LOG_A_ID $true
$logSearchNarrowCompany3 = Req GET "/log-audit-search?q=$LOG_SEARCH_CODE_A&top_k=20&company_id=$CID" $null $TOKEN
CheckLogSearchContains "감사로그 검색 - company_id 좁히기(CID) A 포함 #3" $logSearchNarrowCompany3 $LOG_A_ID $true
} # end if (-not $SkipRagTests)

# ============================================================
# 15. AUTH - 비밀번호 변경 / 로그아웃
# ============================================================
Section "15. AUTH / 비밀번호 변경 · 로그아웃"

# 비밀번호 변경 #1 성공 시 SP_UPDATE_PASSWORD가 모든 세션 종료 → TOKEN 무효화
Check "비밀번호 변경 #1" (Req PATCH /auth/password @{ current_password="1234"; new_password="1234!" } $TOKEN)
$r2     = Req POST /auth/login @{ login_id="sa"; password="1234!" }
$TOKEN2 = $r2.data.access_token
# TOKEN2로 재시도 — 이미 변경된 비밀번호를 current로 쓰면 10002
Check "비밀번호 변경 #2" (Req PATCH /auth/password @{ current_password="1234"; new_password="1234!" } $TOKEN2) 10002
Check "비밀번호 변경 #3" (Req PATCH /auth/password @{ current_password="1234"; new_password="1234!" } $TOKEN2) 10002

Check "변경 후 로그인 #1" $r2
Check "변경 후 로그인 #2" (Req POST /auth/login @{ login_id="sa"; password="1234!" })
Check "변경 후 로그인 #3" (Req POST /auth/login @{ login_id="sa"; password="1234!" })
Check "이전 비밀번호 로그인 실패 #1" (Req POST /auth/login @{ login_id="sa"; password="1234" }) 10001
Check "이전 비밀번호 로그인 실패 #2" (Req POST /auth/login @{ login_id="sa"; password="1234" }) 10001
Check "이전 비밀번호 로그인 실패 #3" (Req POST /auth/login @{ login_id="sa"; password="1234" }) 10001

# 비밀번호 원복
Check "비밀번호 원복"     (Req PATCH /auth/password @{ current_password="1234!"; new_password="1234" } $TOKEN2)
Check "원복 후 로그인 #1" (Req POST /auth/login @{ login_id="sa"; password="1234" })
Check "원복 후 로그인 #2" (Req POST /auth/login @{ login_id="sa"; password="1234" })
Check "원복 후 로그인 #3" (Req POST /auth/login @{ login_id="sa"; password="1234" })

# 로그아웃
$s1 = Req POST /auth/login @{ login_id="sa"; password="1234" }
$s2 = Req POST /auth/login @{ login_id="sa"; password="1234" }
$s3 = Req POST /auth/login @{ login_id="sa"; password="1234" }
Check "로그아웃 #1" (Req POST /auth/logout $null $s1.data.access_token)
Check "로그아웃 #2" (Req POST /auth/logout $null $s2.data.access_token)
Check "로그아웃 #3" (Req POST /auth/logout $null $s3.data.access_token)
Check "로그아웃 후 me 차단 #1" (Req GET /auth/me $null $s1.data.access_token) 10009
Check "로그아웃 후 me 차단 #2" (Req GET /auth/me $null $s2.data.access_token) 10009
Check "로그아웃 후 me 차단 #3" (Req GET /auth/me $null $s3.data.access_token) 10009

# ============================================================
# 결과 요약
# ============================================================
Write-Host ""
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  결과 요약" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  PASS : $PASS" -ForegroundColor Green
Write-Host "  FAIL : $FAIL" -ForegroundColor $(if ($FAIL -eq 0) { "Green" } else { "Red" })
Write-Host "  TOTAL: $($PASS + $FAIL)"
Write-Host "================================================================" -ForegroundColor Cyan

if ($FAIL -gt 0) {
  exit 1
}
exit 0
