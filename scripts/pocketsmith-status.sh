#!/usr/bin/env bash
#
# pocketsmith-status.sh - Query financial data from the PocketSmith API
#
# Usage: ./pocketsmith-status.sh [--raw] [--json] [--transactions] [--budgets]
#                                [--subscriptions] [--days N] [--account NAME]
#   (default)         Account summary with balances
#   --raw             Output raw JSON from the API
#   --json            Output parsed JSON with normalised structure
#   --transactions    Recent transactions (default: last 7 days)
#   --budgets         Budget progress for the current month
#   --subscriptions   Detected recurring payments (90-day window)
#   --days N          Transaction history period (default: 7)
#   --account NAME    Filter by account or institution name (partial match)
#
# Requires: curl, jq (1.6+)
# Environment: POCKETSMITH_API_KEY

set -euo pipefail

# --- Dependency checks ---

for cmd in curl jq; do
  if ! command -v "$cmd" &>/dev/null; then
    echo "Error: Required command '$cmd' not found. Install it and try again." >&2
    exit 1
  fi
done

# --- Configuration ---

API_BASE="https://api.pocketsmith.com/v2"
MAX_PAGES=50
POCKETSMITH_API_KEY="${POCKETSMITH_API_KEY:-}"

if [ -z "$POCKETSMITH_API_KEY" ]; then
  echo "Error: POCKETSMITH_API_KEY environment variable is not set." >&2
  echo "Generate a developer key at: PocketSmith > Profile > Security & integrations > Manage developer keys" >&2
  exit 1
fi

if ! [[ "$POCKETSMITH_API_KEY" =~ ^[A-Za-z0-9_-]+$ ]]; then
  echo "Error: POCKETSMITH_API_KEY contains invalid characters." >&2
  exit 1
fi

# --- Argument parsing ---

OUTPUT_MODE="formatted"
DAYS=7
ACCOUNT_FILTER=""
MODE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --raw)            OUTPUT_MODE="raw"; shift ;;
    --json)           OUTPUT_MODE="json"; shift ;;
    --transactions)
      if [ -n "$MODE" ]; then
        echo "Error: Cannot combine --$MODE with --transactions." >&2; exit 1
      fi
      MODE="transactions"; shift ;;
    --budgets)
      if [ -n "$MODE" ]; then
        echo "Error: Cannot combine --$MODE with --budgets." >&2; exit 1
      fi
      MODE="budgets"; shift ;;
    --subscriptions)
      if [ -n "$MODE" ]; then
        echo "Error: Cannot combine --$MODE with --subscriptions." >&2; exit 1
      fi
      MODE="subscriptions"; shift ;;
    --days)
      shift
      if [[ $# -eq 0 ]] || [[ "$1" == --* ]]; then
        echo "Error: --days requires a numeric value." >&2
        exit 1
      fi
      DAYS="$1"; shift ;;
    --days=*)
      DAYS="${1#--days=}"; shift ;;
    --account)
      shift
      if [[ $# -eq 0 ]] || [[ "$1" == --* ]]; then
        echo "Error: --account requires a name." >&2
        exit 1
      fi
      ACCOUNT_FILTER="$1"; shift ;;
    --account=*)
      ACCOUNT_FILTER="${1#--account=}"; shift ;;
    --help|-h)
      echo "Usage: $0 [--raw] [--json] [--transactions] [--budgets] [--subscriptions] [--days N] [--account NAME]"
      echo "  (default)         Account summary with balances"
      echo "  --raw             Output raw JSON from the API"
      echo "  --json            Output parsed JSON with normalised structure"
      echo "  --transactions    Recent transactions (default: last 7 days)"
      echo "  --budgets         Budget progress for the current month"
      echo "  --subscriptions   Detected recurring payments (90-day window)"
      echo "  --days N          Transaction history period (default: 7)"
      echo "  --account NAME    Filter by account or institution name (partial match)"
      echo ""
      echo "Environment: POCKETSMITH_API_KEY"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

# Validate --days is a positive integer
if ! [[ "$DAYS" =~ ^[0-9]+$ ]] || [ "$DAYS" -eq 0 ] || [ "$DAYS" -gt 3650 ]; then
  echo "Error: --days must be between 1 and 3650, got '$DAYS'." >&2
  exit 1
fi

# Warn about ignored flags
if [ "$MODE" = "subscriptions" ] && [ -n "$ACCOUNT_FILTER" ]; then
  echo "Warning: --account is not supported with --subscriptions; showing all accounts." >&2
fi

# --- Helper functions ---

# Portable date helpers
date_days_ago() {
  local days="$1" fmt="${2:-%Y-%m-%d}"
  if [[ "$OSTYPE" == "darwin"* ]]; then
    date "-v-${days}d" "+$fmt"
  else
    date -d "-${days} days" "+$fmt"
  fi
}

date_today() {
  date '+%Y-%m-%d'
}

date_first_of_month() {
  if [[ "$OSTYPE" == "darwin"* ]]; then
    date -v1d '+%Y-%m-%d'
  else
    date -d "$(date '+%Y-%m-01')" '+%Y-%m-%d'
  fi
}

# API request helper — rejects redirects to prevent credential leak
api_get() {
  local url="$1" context="$2"
  local response http_code

  response=$(curl -s -w '\n%{http_code}' \
    --max-redirs 0 \
    --config <(printf -- '-H "X-Developer-Key: %s"\n' "$POCKETSMITH_API_KEY") \
    -H "Accept: application/json" \
    "$url" --max-time 30) || {
    echo "Error: Failed to connect to PocketSmith API during $context (network error or timeout)." >&2
    return 1
  }

  http_code="${response##*$'\n'}"
  response="${response%$'\n'*}"

  if ! [[ "$http_code" =~ ^[0-9]+$ ]]; then
    echo "Error: Could not determine HTTP status from PocketSmith API during $context." >&2
    return 1
  fi

  if [ "$http_code" -eq 401 ]; then
    echo "Error: HTTP 401 from PocketSmith — invalid API key. Check POCKETSMITH_API_KEY." >&2
    return 1
  fi

  if [ "$http_code" -eq 403 ]; then
    echo "Error: HTTP 403 from PocketSmith — insufficient permissions for $context." >&2
    return 1
  fi

  if [ "$http_code" -eq 404 ]; then
    echo "Error: HTTP 404 from PocketSmith during $context — resource not found." >&2
    return 1
  fi

  if [ "$http_code" -eq 429 ]; then
    echo "Error: HTTP 429 from PocketSmith — rate limited. Try again later." >&2
    return 1
  fi

  if [ "$http_code" -ge 400 ]; then
    local msg
    msg=$(echo "$response" | jq -r '.error // .message // empty' 2>/dev/null | head -c 200)
    echo "Error: HTTP $http_code from PocketSmith during $context${msg:+: $msg}" >&2
    return 1
  fi

  if ! echo "$response" | jq empty 2>/dev/null; then
    echo "Error: Invalid response from PocketSmith API during $context." >&2
    return 1
  fi

  echo "$response"
}

# Paginated API request — fetches all pages and returns merged JSON array
api_get_all() {
  local base_url="$1" context="$2"
  local all_results="[]"
  local page=1
  local per_page=1000
  local separator

  if [[ "$base_url" == *"?"* ]]; then
    separator="&"
  else
    separator="?"
  fi

  while true; do
    local url="${base_url}${separator}per_page=${per_page}&page=${page}"
    local response

    response=$(api_get "$url" "$context (page $page)") || return 1

    IFS=$'\t' read -r response_type page_count < <(echo "$response" | jq -r '[type, length] | @tsv')

    if [ "$response_type" != "array" ]; then
      echo "Error: Expected array from PocketSmith API during $context, got $response_type." >&2
      return 1
    fi

    if [ "$page_count" -eq 0 ]; then
      break
    fi

    all_results=$(echo "$all_results" "$response" | jq -s '.[0] + .[1]')

    if [ "$page_count" -lt "$per_page" ]; then
      break
    fi

    page=$((page + 1))

    if [ "$page" -gt "$MAX_PAGES" ]; then
      echo "Warning: Pagination limit reached ($MAX_PAGES pages). Results may be incomplete." >&2
      break
    fi
  done

  echo "$all_results"
}

# Format currency amount with 2 decimal places
format_currency() {
  local amount="$1"
  LC_NUMERIC=en_AU.UTF-8 printf "%'.2f" "$amount" 2>/dev/null || printf "%.2f" "$amount"
}

# --- Get user ID ---

USER_RESPONSE=$(api_get "${API_BASE}/me" "user info") || exit 1

IFS=$'\t' read -r USER_ID USER_NAME BASE_CURRENCY < <(
  echo "$USER_RESPONSE" | jq -r '[
    (.id | tostring),
    (.name // "Unknown"),
    (.base_currency_code // "AUD")
  ] | @tsv'
)

if [ -z "$USER_ID" ] || [ "$USER_ID" = "null" ]; then
  echo "Error: Could not determine PocketSmith user ID." >&2
  exit 1
fi

if ! [[ "$USER_ID" =~ ^[0-9]+$ ]]; then
  echo "Error: Unexpected user ID from PocketSmith API: '${USER_ID}'." >&2
  exit 1
fi

# --- Subscriptions mode ---

if [ "$MODE" = "subscriptions" ]; then
  # Fetch events (recurring transactions from forecast)
  # The events endpoint requires start_date and end_date parameters
  SUB_START=$(date_days_ago 90)
  SUB_END=$(date_today)
  EVENTS=$(api_get_all "${API_BASE}/users/${USER_ID}/events?start_date=${SUB_START}&end_date=${SUB_END}" "events") || exit 1

  # Fetch 90 days of debit transactions for pattern detection
  SUB_TRANSACTIONS=$(api_get_all "${API_BASE}/users/${USER_ID}/transactions?start_date=${SUB_START}&end_date=${SUB_END}" "subscription transactions") || exit 1

  if [ "$OUTPUT_MODE" = "raw" ]; then
    echo "$EVENTS" "$SUB_TRANSACTIONS" | jq -s '{events: .[0], transactions: .[1]}'
    exit 0
  fi

  # Parse forecast events into recurring subscriptions
  # Events API returns individual occurrences — deduplicate by series_id
  # Events have no payee/title field; use note, then category name as label
  PARSED_EVENTS=$(echo "$EVENTS" | jq '[
    [.[] | select(.repeat_type != null and .repeat_type != "" and .repeat_type != "none")] |
    group_by(.series_id) |
    .[] | .[0] |
    {
      payee: (.note // .category.title // "Unknown"),
      amount: ((.amount // 0) | fabs),
      category: (.category.title // "Uncategorised"),
      repeat_type: .repeat_type,
      repeat_interval: (.repeat_interval // 1)
    }
  ]')

  # Calculate monthly cost for each event
  EVENTS_WITH_MONTHLY=$(echo "$PARSED_EVENTS" | jq '[
    .[] | . + {
      monthly_cost: (
        if .repeat_type == "weekly" then .amount * 4.33 / .repeat_interval
        elif .repeat_type == "fortnightly" then .amount * 2.17 / .repeat_interval
        elif .repeat_type == "monthly" then .amount / .repeat_interval
        elif .repeat_type == "yearly" then .amount / 12 / .repeat_interval
        elif .repeat_type == "quarterly" then .amount / 3 / .repeat_interval
        else .amount
        end
      ),
      frequency: (
        if .repeat_type == "weekly" then
          if .repeat_interval == 1 then "/wk"
          elif .repeat_interval == 2 then "/fn"
          else "/\(.repeat_interval)wk"
          end
        elif .repeat_type == "fortnightly" then "/fn"
        elif .repeat_type == "monthly" then
          if .repeat_interval == 1 then "/mo"
          elif .repeat_interval == 3 then "/qtr"
          elif .repeat_interval == 6 then "/6mo"
          elif .repeat_interval == 12 then "/yr"
          else "/\(.repeat_interval)mo"
          end
        elif .repeat_type == "yearly" then "/yr"
        elif .repeat_type == "quarterly" then "/qtr"
        else "/mo"
        end
      )
    }
  ] | sort_by(-.monthly_cost)')

  # Detect recurring debit patterns: group by payee, filter for consistent amounts at regular intervals
  DETECTED=$(echo "$SUB_TRANSACTIONS" | jq '
    [.[] | select(.amount < 0)] |

    group_by(
      (.payee // .original_payee // "unknown")
      | ascii_downcase
      | gsub("\\s+[0-9]+$"; "")
      | gsub("[[:space:]]+$"; "")
    ) |

    [.[] |
      select(length >= 3) |
      {
        payee: (.[0].payee // .[0].original_payee // "Unknown"),
        occurrences: length,
        amounts: [.[].amount | fabs],
        dates: [.[].date] | sort
      } |
      . + {
        avg_amount: (.amounts | add / length),
        min_amount: (.amounts | min),
        max_amount: (.amounts | max)
      } |
      select(.avg_amount > 0) |
      select((.max_amount - .min_amount) / .avg_amount < 0.10 or .max_amount == .min_amount) |

      . + {
        intervals: (
          if (.dates | length) > 1 then
            [range(1; .dates | length) as $i |
              ((.dates[$i] | strptime("%Y-%m-%d") | mktime) -
               (.dates[$i-1] | strptime("%Y-%m-%d") | mktime)) / 86400
            ]
          else [30]
          end
        )
      } |
      . + {
        avg_interval: (.intervals | add / length)
      } |
      select(.avg_interval > 0) |
      . + {
        frequency: (
          if .avg_interval <= 10 then "/wk"
          elif .avg_interval <= 18 then "/fn"
          elif .avg_interval <= 45 then "/mo"
          elif .avg_interval <= 100 then "/qtr"
          else "/yr"
          end
        ),
        monthly_cost: (.avg_amount * 30.44 / .avg_interval)
      }
    ] | sort_by(-.monthly_cost)
  ')

  if [ "$OUTPUT_MODE" = "json" ]; then
    echo "$EVENTS_WITH_MONTHLY" "$DETECTED" | jq -s --arg currency "$BASE_CURRENCY" '{
      from_events: [.[0][] | {payee, amount, frequency, category, monthly_cost}],
      detected_from_transactions: [.[1][] | {payee, approximate_amount: .avg_amount, frequency, occurrences, monthly_cost}],
      currency: $currency,
      events_monthly_total: ([.[0][].monthly_cost] | add // 0),
      detected_monthly_total: ([.[1][].monthly_cost] | add // 0)
    }'
    exit 0
  fi

  # --- Formatted subscriptions output ---
  echo ""
  echo "============================================"
  echo "  PocketSmith — Subscriptions"
  echo "============================================"

  EVENT_COUNT=$(echo "$EVENTS_WITH_MONTHLY" | jq 'length')
  if [ "$EVENT_COUNT" -gt 0 ]; then
    echo ""
    echo "  From forecast events:"
    echo "  ------------------------------------"
    while IFS=$'\t' read -r payee amount freq category; do
      printf "    %-24s \$%s%-6s  %s\n" "$payee" "$amount" "$freq" "$category"
    done < <(echo "$EVENTS_WITH_MONTHLY" | jq -r '.[] | [
      (.payee | gsub("[\\t\\n\\r]"; " "))[:24],
      (.amount | . * 100 | round / 100 | tostring),
      .frequency,
      .category
    ] | @tsv')
  fi

  DETECTED_COUNT=$(echo "$DETECTED" | jq 'length')
  if [ "$DETECTED_COUNT" -gt 0 ]; then
    echo ""
    echo "  Detected from transactions (last 90 days):"
    echo "  ------------------------------------"
    while IFS=$'\t' read -r payee amount freq count; do
      printf "    %-24s ~\$%s%-6s  (%s occurrences)\n" "$payee" "$amount" "$freq" "$count"
    done < <(echo "$DETECTED" | jq -r '.[] | [
      (.payee | gsub("[\\t\\n\\r]"; " "))[:24],
      (.avg_amount | . * 100 | round / 100 | tostring),
      .frequency,
      (.occurrences | tostring)
    ] | @tsv')
  fi

  if [ "$EVENT_COUNT" -eq 0 ] && [ "$DETECTED_COUNT" -eq 0 ]; then
    echo ""
    echo "  No recurring payments found."
  fi

  EVENTS_TOTAL=$(echo "$EVENTS_WITH_MONTHLY" | jq '[.[].monthly_cost] | add // 0 | . * 100 | round / 100')
  DETECTED_TOTAL=$(echo "$DETECTED" | jq '[.[].monthly_cost] | add // 0 | . * 100 | round / 100')

  echo ""
  echo "============================================"
  echo "  \$${EVENTS_TOTAL}/mo from events | ~\$${DETECTED_TOTAL}/mo detected"
  echo "  Fetched at: $(date '+%Y-%m-%d %H:%M:%S')"
  echo "============================================"
  exit 0
fi

# --- Fetch accounts ---

ACCOUNTS_RESPONSE=$(api_get_all "${API_BASE}/users/${USER_ID}/accounts" "accounts") || exit 1

# Apply account filter if specified
if [ -n "$ACCOUNT_FILTER" ]; then
  ACCOUNTS_RESPONSE=$(echo "$ACCOUNTS_RESPONSE" | jq --arg filter "$ACCOUNT_FILTER" '[
    .[] | select(
      (.title // "" | ascii_downcase | contains($filter | ascii_downcase)) or
      (.institution.title // "" | ascii_downcase | contains($filter | ascii_downcase))
    )
  ]')
fi

# --- Transactions mode ---

if [ "$MODE" = "transactions" ]; then
  START_DATE=$(date_days_ago "$DAYS")
  END_DATE=$(date_today)

  # Use account-specific endpoint if filtered, otherwise fetch all
  if [ -n "$ACCOUNT_FILTER" ]; then
    TRANSACTIONS="[]"
    while read -r acct_id; do
      ACCT_TXNS=$(api_get_all "${API_BASE}/accounts/${acct_id}/transactions?start_date=${START_DATE}&end_date=${END_DATE}" "transactions for account $acct_id") || exit 1
      TRANSACTIONS=$(echo "$TRANSACTIONS" "$ACCT_TXNS" | jq -s '.[0] + .[1]')
    done < <(echo "$ACCOUNTS_RESPONSE" | jq -r '.[].id')
  else
    TXN_URL="${API_BASE}/users/${USER_ID}/transactions?start_date=${START_DATE}&end_date=${END_DATE}"
    TRANSACTIONS=$(api_get_all "$TXN_URL" "transactions") || exit 1
  fi

  if [ "$OUTPUT_MODE" = "raw" ]; then
    echo "$TRANSACTIONS" | jq .
    exit 0
  fi

  # Sort by date descending
  TRANSACTIONS=$(echo "$TRANSACTIONS" | jq 'sort_by(.date) | reverse')

  if [ "$OUTPUT_MODE" = "json" ]; then
    echo "$TRANSACTIONS" | jq --arg currency "$BASE_CURRENCY" '{
      transactions: [.[] | {
        date: .date,
        payee: (.payee // .original_payee // "Unknown"),
        amount: .amount,
        category: (.category.title // "Uncategorised"),
        account: .transaction_account.name,
        note: (.note // null)
      }],
      currency: $currency,
      total_in: ([.[] | select(.amount > 0) | .amount] | add // 0),
      total_out: ([.[] | select(.amount < 0) | .amount] | add // 0 | fabs),
      count: length
    }'
    exit 0
  fi

  # --- Formatted transactions output ---

  TXN_COUNT=$(echo "$TRANSACTIONS" | jq 'length')

  if [ "$TXN_COUNT" -eq 0 ]; then
    echo "No transactions found in the last ${DAYS} days."
    exit 0
  fi

  echo ""
  echo "============================================"
  echo "  PocketSmith — Transactions (last ${DAYS} days)"
  echo "============================================"
  echo ""

  while IFS=$'\t' read -r txn_date payee amount category; do
    printf "  %-12s %-24s %10s    %s\n" "$txn_date" "$payee" "\$${amount}" "$category"
  done < <(echo "$TRANSACTIONS" | jq -r '.[] | [
    .date,
    ((.payee // .original_payee // "Unknown") | gsub("[\\t\\n\\r]"; " "))[:24],
    (.amount | . * 100 | round / 100 | tostring),
    (.category.title // "Uncategorised")
  ] | @tsv')

  TOTAL_IN=$(echo "$TRANSACTIONS" | jq '[.[] | select(.amount > 0) | .amount] | add // 0 | . * 100 | round / 100')
  TOTAL_OUT=$(echo "$TRANSACTIONS" | jq '[.[] | select(.amount < 0) | .amount] | add // 0 | fabs | . * 100 | round / 100')

  echo ""
  echo "============================================"
  echo "  ${TXN_COUNT} transactions | \$${TOTAL_IN} in | \$${TOTAL_OUT} out"
  echo "  Fetched at: $(date '+%Y-%m-%d %H:%M:%S')"
  echo "============================================"
  exit 0
fi

# --- Budgets mode ---

if [ "$MODE" = "budgets" ]; then
  START_DATE=$(date_first_of_month)
  END_DATE=$(date_today)

  BUDGETS=$(api_get "${API_BASE}/users/${USER_ID}/budget_summary?period=months&interval=1&start_date=${START_DATE}&end_date=${END_DATE}" "budget summary") || exit 1

  if [ "$OUTPUT_MODE" = "raw" ]; then
    echo "$BUDGETS" | jq .
    exit 0
  fi

  if [ "$OUTPUT_MODE" = "json" ]; then
    echo "$BUDGETS" | jq --arg currency "$BASE_CURRENCY" --arg start "$START_DATE" --arg end "$END_DATE" '{
      budgets: [if type == "array" then .[] | select(.total_budget != null and .total_budget != 0) | {
        category: (.category.title // "Unknown"),
        actual: ((.total_actual // 0) | fabs),
        budget: ((.total_budget // 0) | fabs),
        percentage: (if .total_budget != 0 then (((.total_actual // 0) | fabs) / ((.total_budget // 0) | fabs) * 100 | round) else 0 end)
      } else empty end],
      currency: $currency,
      period_start: $start,
      period_end: $end
    }'
    exit 0
  fi

  # --- Formatted budgets output ---

  echo ""
  echo "============================================"
  echo "  PocketSmith — Budget Progress"
  echo "============================================"
  echo ""

  echo "$BUDGETS" | jq -r '
    if type == "array" then
      [.[] |
        select(.total_budget != null and .total_budget != 0) |
        {
          category: (.category.title // "Unknown"),
          actual: ((.total_actual // 0) | fabs),
          budget: ((.total_budget // 0) | fabs),
          pct: (if .total_budget != 0 then (((.total_actual // 0) | fabs) / ((.total_budget // 0) | fabs) * 100) else 0 end)
        }
      ] | sort_by(-.pct) | .[] |
      "\(.category)\t\(.actual | . * 100 | round / 100)\t\(.budget | . * 100 | round / 100)\t\(.pct | round)"
    else
      empty
    end
  ' | while IFS=$'\t' read -r category actual budget pct; do
    # Build progress bar (10 chars)
    filled=$((pct / 10))
    if [ "$filled" -lt 0 ]; then filled=0; fi
    if [ "$filled" -gt 10 ]; then filled=10; fi
    empty=$((10 - filled))
    bar=""
    for _ in $(seq 1 "$filled" 2>/dev/null); do bar="${bar}█"; done
    for _ in $(seq 1 "$empty" 2>/dev/null); do bar="${bar}░"; done

    # Warning indicator
    warn=""
    if [ "$pct" -ge 90 ]; then warn="  ⚠"; fi

    printf "  %-20s \$%-6s / \$%-6s %3s%%  %s%s\n" "$category" "$actual" "$budget" "$pct" "$bar" "$warn"
  done

  echo ""
  echo "============================================"
  echo "  Fetched at: $(date '+%Y-%m-%d %H:%M:%S')"
  echo "============================================"
  exit 0
fi

# --- Default mode: Account summary ---

if [ "$OUTPUT_MODE" = "raw" ]; then
  echo "$ACCOUNTS_RESPONSE" | jq .
  exit 0
fi

# Group accounts by institution
INSTITUTIONS=$(echo "$ACCOUNTS_RESPONSE" | jq '[
  group_by(.institution.title // "Other") |
  .[] | {
    name: (.[0].institution.title // "Other"),
    accounts: [.[] | {
      name: .title,
      type: .type,
      balance: (.current_balance // 0),
      balance_in_base: (.current_balance_in_base_currency // .current_balance // 0),
      currency: (.currency_code // "AUD"),
      is_net_worth: (.is_net_worth // true)
    }]
  }
] | sort_by(.name)')

# Calculate net worth (only accounts flagged for net worth)
NET_WORTH=$(echo "$ACCOUNTS_RESPONSE" | jq '[
  .[] | select(.is_net_worth == true) |
  (.current_balance_in_base_currency // .current_balance // 0)
] | add // 0 | . * 100 | round / 100')

if [ "$OUTPUT_MODE" = "json" ]; then
  echo "$INSTITUTIONS" | jq --argjson net_worth "$NET_WORTH" \
    --arg user_name "$USER_NAME" \
    --arg user_id "$USER_ID" \
    --arg currency "$BASE_CURRENCY" \
    '{
      user: {id: ($user_id | tonumber), name: $user_name, base_currency: $currency},
      institutions: .,
      net_worth: $net_worth,
      fetched_at: (now | strftime("%Y-%m-%dT%H:%M:%S"))
    }'
  exit 0
fi

# --- Formatted account summary ---

ACCOUNT_COUNT=$(echo "$ACCOUNTS_RESPONSE" | jq 'length')

if [ "$ACCOUNT_COUNT" -eq 0 ]; then
  if [ -n "$ACCOUNT_FILTER" ]; then
    echo "No accounts matching '${ACCOUNT_FILTER}'."
  else
    echo "No accounts found."
  fi
  exit 0
fi

echo ""
echo "============================================"
echo "  PocketSmith — Account Summary"
echo "============================================"

echo "$INSTITUTIONS" | jq -r '.[] | .name' | while read -r inst_name; do
  echo ""
  echo "  ${inst_name}"
  echo "  ------------------------------------"

  echo "$INSTITUTIONS" | jq -r --arg inst "$inst_name" '
    .[] | select(.name == $inst) | .accounts[] |
    "\(.name)\t\(.balance)"
  ' | while IFS=$'\t' read -r acct_name acct_balance; do
    printf "    %-24s \$%s\n" "$acct_name" "$(format_currency "$acct_balance")"
  done
done

echo ""
echo "============================================"
echo "  Net Worth:  \$$(format_currency "$NET_WORTH")"
echo "  Fetched at: $(date '+%Y-%m-%d %H:%M:%S')"
echo "============================================"
