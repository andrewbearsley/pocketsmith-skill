# Heartbeat - PocketSmith

Add the following checklist item to the agent's workspace `HEARTBEAT.md` to enable
automatic finance monitoring on the heartbeat cycle:

```markdown
- [ ] Check finances via the pocketsmith skill. If there are new transactions
      since the last check, include a brief summary (total in, total out, any
      large transactions). Alert me if any budget category is over 90% or if
      bank feeds seem stale. Don't message me if there's nothing new.
```

## What the agent will do on each heartbeat

1. Fetch account balances and recent transactions via the PocketSmith API
2. Compare to last known state (from agent memory)
3. Check for budget categories approaching or exceeding their limit
4. Check for transaction staleness (no new transactions in 3+ days)
5. **Only notify the user if there are new transactions or something is wrong.** Silent otherwise

## Alert thresholds

| Condition | Action |
|-----------|--------|
| No transactions in 3 days | Medium alert (bank feeds may be stale) |
| Budget category over 90% | Note in summary |
| API key invalid (401) | Alert immediately (key may be revoked) |
| API error (non-transient) | Alert with error details |
