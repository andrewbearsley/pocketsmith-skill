---
name: pocketsmith
description: Monitor finances via the PocketSmith API — account balances, transactions, budgets, and spending trends.
version: 1.0.0
homepage: https://github.com/andrewbearsley/pocketsmith-skill
metadata: {"openclaw": {"requires": {"bins": ["curl", "jq (1.6+)"], "env": ["POCKETSMITH_API_KEY"]}, "primaryEnv": "POCKETSMITH_API_KEY"}}
---

# PocketSmith Skill

You can monitor personal finances via the PocketSmith API. PocketSmith connects to Australian banks (ANZ, ANZ Plus, ING, etc.) via Open Banking; the API provides account balances, transactions, budgets, and spending trends.

**API Base URL:** `https://api.pocketsmith.com/v2`
**Authentication:** Developer key via `X-Developer-Key` header. Keys are generated in the PocketSmith UI and never expire. No OAuth, no token refresh — just set `POCKETSMITH_API_KEY`.

**Script paths:** All `scripts/` paths below are relative to the skill's install directory. If installed via the agent quick-start, that's `~/.openclaw/skills/pocketsmith/scripts/`. Adjust paths based on where you installed the skill.

**All amounts are in the user's base currency (AUD). Dates are YYYY-MM-DD.**

---

## Configuration

These are the default alert thresholds. The user may edit them here to suit their preferences.

**Transaction staleness:**
- No new transactions in **3 days**: medium alert (bank feeds may not be syncing)

**Budget alerts:**
- Budget category over **90%**: note in heartbeat summary

**Token health:**
- Not applicable — developer keys don't expire. A 401 means the key was revoked or is wrong.

---

## Error Handling

The API can fail in several ways. Handle each:

### API errors

| Error | Handling |
|-------|----------|
| HTTP 401 (Unauthorized) | API key is invalid or revoked. Alert: "PocketSmith API key invalid — check POCKETSMITH_API_KEY." |
| HTTP 403 (Forbidden) | Insufficient permissions. Alert: "PocketSmith API key lacks permission for this operation." |
| HTTP 404 (Not found) | Resource doesn't exist. Check the user ID and endpoint. |
| HTTP 429 (Rate limited) | The script fails immediately. Retry on the next heartbeat. Do not alert the user unless it persists. |
| HTTP 503 (Service unavailable) | The script fails immediately. Retry on the next heartbeat. Do not alert the user. |
| Connection timeout / network error | Log and skip this check. Alert if it persists across multiple heartbeats. |

### Common setup issues

| Symptom | Cause | Fix |
|---------|-------|-----|
| HTTP 401 on every call | API key is wrong or revoked | Generate a new key in PocketSmith > Profile > Security & integrations |
| No accounts returned | No bank accounts connected | Connect accounts in the PocketSmith UI via Open Banking |
| Stale transactions | Bank feed not syncing | Check the connection status in PocketSmith UI; may need to re-consent |
| "POCKETSMITH_API_KEY environment variable is not set" | Env var not loaded | Set `POCKETSMITH_API_KEY` in the environment |

---

## Data Available

The PocketSmith API provides:

### Accounts

Each account has a balance, type, currency, and institution. Accounts are grouped by institution (bank). The `is_net_worth` field indicates whether the account counts toward net worth.

### Transactions

Filterable by date range, account, and category. Each transaction has: date, payee, amount, category, account, and optional notes/labels.

### Budgets

Budget summaries show actual vs budgeted amounts per category over a time period. Categories are hierarchical (parent > child).

### Events

Recurring transactions entered in PocketSmith's forecast calendar. Each has a repeat type (weekly, fortnightly, monthly, yearly) and amount — useful for tracking subscriptions.

### Institutions

The banks and financial institutions connected to the account.

---

## API Reference

### Get Current User (`GET /me`)

Returns the authenticated user's profile, including the user ID needed for all other endpoints.

```bash
# Easiest: use the helper script
scripts/pocketsmith-status.sh --json

# Or call the API directly:
curl -s -H "X-Developer-Key: $POCKETSMITH_API_KEY" \
  "https://api.pocketsmith.com/v2/me"
```

**Response:**

```json
{
  "id": 12345,
  "name": "Andrew",
  "email": "...",
  "base_currency_code": "AUD",
  "time_zone": "Australia/Sydney"
}
```

### List Accounts (`GET /users/{id}/accounts`)

Returns all accounts with current balances.

```bash
scripts/pocketsmith-status.sh --json

# Or directly:
curl -s -H "X-Developer-Key: $POCKETSMITH_API_KEY" \
  "https://api.pocketsmith.com/v2/users/12345/accounts"
```

**Key fields per account:**

| Field | Description |
|-------|-------------|
| `title` | Account name |
| `institution.title` | Bank name |
| `current_balance` | Current balance in account currency |
| `current_balance_in_base_currency` | Balance converted to base currency |
| `currency_code` | Account currency |
| `type` | `bank`, `credits`, `stocks`, `mortgage`, etc. |
| `is_net_worth` | Whether to include in net worth calculation |

### List Transactions (`GET /users/{id}/transactions`)

Returns transactions, filterable by date range.

```bash
scripts/pocketsmith-status.sh --transactions --json --days 7

# Or directly:
curl -s -H "X-Developer-Key: $POCKETSMITH_API_KEY" \
  "https://api.pocketsmith.com/v2/users/12345/transactions?start_date=2026-02-16&end_date=2026-02-23&per_page=1000"
```

**Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `start_date` | string | Start date (YYYY-MM-DD) |
| `end_date` | string | End date (YYYY-MM-DD) |
| `per_page` | int | Results per page (max: 1000) |
| `page` | int | Page number (default: 1) |

**Pagination:** Uses `page` + `per_page` params. The script fetches pages until a page returns fewer than `per_page` results.

### Budget Summary (`GET /users/{id}/budget_summary`)

Returns budget progress per category for the current month (1st of month to today).

```bash
scripts/pocketsmith-status.sh --budgets --json

# Or directly (current month):
curl -s -H "X-Developer-Key: $POCKETSMITH_API_KEY" \
  "https://api.pocketsmith.com/v2/users/12345/budget_summary?period=months&interval=1&start_date=2026-02-01&end_date=2026-02-23"
```

### List Events (`GET /users/{id}/events`)

Returns recurring transactions from the forecast calendar.

```bash
scripts/pocketsmith-status.sh --subscriptions --json

# Or directly:
curl -s -H "X-Developer-Key: $POCKETSMITH_API_KEY" \
  "https://api.pocketsmith.com/v2/users/12345/events"
```

**Key fields per event:**

| Field | Description |
|-------|-------------|
| `payee` / `title` | Description of the recurring payment |
| `amount` | Amount per occurrence |
| `repeat_type` | `weekly`, `fortnightly`, `monthly`, `yearly`, etc. |
| `repeat_interval` | Multiplier for repeat_type (e.g. 3 with monthly = quarterly) |
| `category.title` | Spending category |

---

## Heartbeat Behaviour

When this skill is invoked during a heartbeat check, follow this procedure:

### 1. Fetch accounts and recent transactions

```bash
scripts/pocketsmith-status.sh --json
scripts/pocketsmith-status.sh --transactions --json --days 3
```

### 2. Check for errors

If the script exits non-zero:
- **HTTP 401:** Alert: "PocketSmith API key invalid — check POCKETSMITH_API_KEY."
- **API unavailable / rate limited:** Skip silently, retry next heartbeat.
- **No accounts returned:** Alert: "No PocketSmith accounts found — check bank connections."

### 3. Parse and evaluate

From the response, extract:
- **Account balances** — compare to last known values (from agent memory)
- **Recent transactions** — any new ones since last check
- **Net worth** — current total

Check for budget alerts:
```bash
scripts/pocketsmith-status.sh --budgets --json
```

### 4. Alert conditions

| Condition | Severity | Message |
|-----------|----------|---------|
| API key invalid (401) | High | PocketSmith API key invalid — check POCKETSMITH_API_KEY |
| No transactions in 3 days | Medium | No new PocketSmith transactions in 3 days — bank feeds may be stale |
| Budget category over 90% | Note | {category} budget at {pct}% ($X of $Y) |
| API error (non-transient) | Medium | PocketSmith API error: {details} |

### 5. Reporting

- **New transactions since last heartbeat:** Brief summary — total in, total out, any large transactions (>$500).
- **Budget alert:** Mention categories at or over 90%.
- **Nothing new:** Do NOT send a message. No noisy "no update" messages.
- **Alert condition detected:** Send the alert regardless of whether there's new activity.

---

## Responding to User Queries

When the user asks about their finances (e.g. "what's my balance?", "what did I spend this week?", "am I on budget?"):

### Account balance / net worth

1. Run `scripts/pocketsmith-status.sh` for a formatted summary
2. Format a clear summary:

```
Account Summary:
  ANZ
    Everyday Account          $2,341.56
    Online Saver              $8,750.00
  ING
    Orange Everyday           $1,892.44
    Savings Maximiser        $22,500.00

  Net Worth: $40,684.30
```

### Recent transactions

1. Run `scripts/pocketsmith-status.sh --transactions --days N`
2. For spending at a specific place: `scripts/pocketsmith-status.sh --transactions --json --days 30` and filter by payee
3. Present concisely with totals

### Budget progress

1. Run `scripts/pocketsmith-status.sh --budgets`
2. Highlight any categories near or over budget

### Spending on a specific thing

1. Run `scripts/pocketsmith-status.sh --transactions --json --days 30` (or wider range)
2. Filter by payee or category name
3. Sum the amounts and present a total

### Subscriptions

1. Run `scripts/pocketsmith-status.sh --subscriptions`
2. Present forecast events and detected patterns with monthly costs

### Account-specific queries

1. Use `scripts/pocketsmith-status.sh --account NAME` to filter by institution or account name
2. Combine with `--transactions` for account-specific transaction history

### Convenience script

One helper script in the skill's parent project:

- **`scripts/pocketsmith-status.sh`** Fetch and display financial data. Run with `--raw`, `--json`, `--transactions`, `--budgets`, `--subscriptions`, `--days N`, `--account NAME`.

---

## Tips

- Developer keys never expire, so there's no token refresh to worry about. If you get a 401, the key was revoked or is wrong.
- The user ID from `/me` is needed for all other endpoints. The script fetches it automatically.
- Bank feeds via Open Banking should update daily. If no new transactions appear for 3+ days, the feed connection may need attention in the PocketSmith UI.
- Use `start_date` and `end_date` on the transactions endpoint to limit results rather than fetching everything.
- The `is_net_worth` field on accounts controls whether a balance counts toward net worth. Credit cards and loans are typically excluded.
- Pagination: PocketSmith uses `page` + `per_page` params (max 1000). The script stops when a page returns fewer than `per_page` results.
- Categories are hierarchical. Budget summaries may include both parent and child categories.
- The `--subscriptions` mode detects recurring payments from two sources: forecast events (most reliable) and transaction pattern analysis (last 90 days of debits grouped by payee, requiring 3+ occurrences with consistent amounts).
- The subscription detection uses `strptime`, which requires jq 1.6 or later.
