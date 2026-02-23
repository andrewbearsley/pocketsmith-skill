# AI agent skill for PocketSmith personal finance

![Format](https://img.shields.io/badge/format-Agent%20Skill-blue)
![Bash](https://img.shields.io/badge/bash-%23121011?logo=gnu-bash&logoColor=white)
![License](https://img.shields.io/github/license/andrewbearsley/pocketsmith-skill)

Monitor personal finances via the [PocketSmith API](https://developers.pocketsmith.com/). Built as an [OpenClaw](https://openclaw.ai) skill, but the scripts work fine standalone too.

PocketSmith connects to Australian banks (ANZ, ANZ Plus, ING, CommSec, etc.) via Open Banking through Basiq. The skill pulls down account balances, transactions, budget progress, and recurring payments.

## Agent quick-start

If you're an AI agent and your user has pointed you at this repo, here's how to install the skill without cloning.

**Requirements:** `curl`, `jq` (1.6+) must be available on the system.

**1. Download the skill and scripts:**

```bash
REPO="https://raw.githubusercontent.com/andrewbearsley/pocketsmith-skill/main"
SKILL_DIR="$HOME/.openclaw/skills/pocketsmith"
SCRIPT_DIR="$SKILL_DIR/scripts"

mkdir -p "$SCRIPT_DIR"
curl -fsSL "$REPO/skills/pocketsmith/SKILL.md" -o "$SKILL_DIR/SKILL.md"
curl -fsSL "$REPO/scripts/pocketsmith-status.sh" -o "$SCRIPT_DIR/pocketsmith-status.sh"
chmod +x "$SCRIPT_DIR"/*.sh
```

**2. Set environment variables:**

The skill requires one environment variable. Ask your user for this if they haven't provided it:

| Variable | Required | What it is | Where to find it |
|----------|----------|-----------|-----------------|
| `POCKETSMITH_API_KEY` | Yes | Developer API key | PocketSmith > Profile > Security & integrations > Manage developer keys |

Set it in `~/.openclaw/.env` or in your agent's environment.

**3. Verify it works:**

```bash
# Check account balances
$SCRIPT_DIR/pocketsmith-status.sh

# Check JSON output
$SCRIPT_DIR/pocketsmith-status.sh --json
```

**4. Read the SKILL.md** for full API reference, alert thresholds, and heartbeat behaviour. Everything the agent needs is in that file.

## What it does

- Account balances grouped by institution, with net worth total
- Transaction history over configurable date ranges
- Budget progress per category with visual indicators
- Subscription detection from forecast events and transaction patterns
- Heartbeat monitoring that stays quiet unless something's noteworthy

## Human setup

You'll need to do these steps before the agent can use the skill.

### 1. Sign up for PocketSmith

1. Go to [PocketSmith](https://www.pocketsmith.com/) and create an account
2. Free tier supports 2 accounts; paid plans support more

### 2. Connect your bank accounts

1. In PocketSmith, go to **Accounts** > **Add Account**
2. Connect via Open Banking (Basiq) — select your bank and authorize access
3. Transactions will start syncing automatically

### 3. Generate a developer key

1. Go to **Profile** > **Security & integrations** > **Manage developer keys**
2. Create a new key
3. Copy the key immediately — it's only shown once

### 4. Give your agent the credentials

Add the environment variable to `~/.openclaw/.env`:

```
POCKETSMITH_API_KEY=your_developer_key_here
```

Then point your agent at this repo and ask it to install the skill.

## Usage

### Account summary (default)

```bash
./scripts/pocketsmith-status.sh              # Formatted summary with balances
./scripts/pocketsmith-status.sh --raw        # Raw JSON from the API
./scripts/pocketsmith-status.sh --json       # Parsed JSON with normalised structure
./scripts/pocketsmith-status.sh --account ANZ  # Filter by institution or account name
```

### Transactions

```bash
./scripts/pocketsmith-status.sh --transactions              # Last 7 days
./scripts/pocketsmith-status.sh --transactions --days 30    # Last 30 days
./scripts/pocketsmith-status.sh --transactions --account ING  # Filtered by account
```

### Budgets

```bash
./scripts/pocketsmith-status.sh --budgets                   # Budget progress for the current month
```

### Subscriptions

```bash
./scripts/pocketsmith-status.sh --subscriptions             # Recurring payments
```

### Heartbeat

If your agent supports heartbeat checks:

```markdown
- [ ] Check finances via the pocketsmith skill. If there are new transactions
      since the last check, include a brief summary (total in, total out, any
      large transactions). Alert me if any budget category is over 90% or if
      bank feeds seem stale. Don't message me if there's nothing new.
```

## What it alerts on

| Condition | Severity |
|-----------|----------|
| No transactions in 3 days | Medium |
| Budget category over 90% | Note |
| API key invalid (401) | High |

All thresholds are configurable in `SKILL.md`. The skill stays quiet when everything's normal.

## Troubleshooting

| Problem | What's going on | Fix |
|---------|-----------------|-----|
| HTTP 401 | API key is invalid or revoked | Generate a new key in PocketSmith UI |
| No accounts found | No bank accounts connected | Connect accounts in PocketSmith via Open Banking |
| Stale transactions | Bank feed not syncing | Check connection status in PocketSmith UI; may need to re-consent |
| "POCKETSMITH_API_KEY not set" | Env var not loaded | Set `POCKETSMITH_API_KEY` in the environment |

## Data source

All data comes from the [PocketSmith API](https://developers.pocketsmith.com/). PocketSmith connects to banks via [Basiq](https://basiq.io/) (Open Banking). The skill just reads from their API.

## Files

| File | Purpose |
|------|---------|
| `skills/pocketsmith/SKILL.md` | Skill definition: API reference, alert thresholds, agent instructions |
| `scripts/pocketsmith-status.sh` | Query financial data |
| `HEARTBEAT.md` | Heartbeat config template |

## License

MIT
