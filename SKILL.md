---
name: system-cleanup
description: Use when the user wants to analyze system performance, clean up processes, free memory, speed up their Mac, audit startup items, or close unnecessary apps. Triggers on "slow Mac", "what's using my memory", "clean up system", "too many processes", "startup items".
---

# System Cleanup

Analyze macOS system state, identify resource hogs, audit startup items, and close/disable approved items.

## When to Use

- User says their Mac is slow, laggy, or running out of memory
- User asks what's consuming resources
- User wants to clean up startup items or login agents
- User asks to close unnecessary processes
- User says "clean up", "free memory", "speed up", "what's running"

## Workflow

```dot
digraph cleanup {
    "Run system-scan.sh" [shape=box];
    "Analyze output" [shape=box];
    "Categorize into safety tiers" [shape=box];
    "Present recommendations table" [shape=box];
    "User approves items?" [shape=diamond];
    "Execute approved actions" [shape=box];
    "Report results" [shape=doublecircle];

    "Run system-scan.sh" -> "Analyze output";
    "Analyze output" -> "Categorize into safety tiers";
    "Categorize into safety tiers" -> "Present recommendations table";
    "Present recommendations table" -> "User approves items?";
    "User approves items?" -> "Execute approved actions" [label="yes"];
    "User approves items?" -> "Report results" [label="no changes"];
    "Execute approved actions" -> "Report results";
}
```

## Step 1: Gather Data

Run the scan script:

```bash
bash ~/.claude/skills/system-cleanup/system-scan.sh
```

## Step 2: Analyze and Categorize

Read the scan output and categorize every item into one of these tiers:

### SAFE TO CLOSE (green)
- Chrome renderer processes (if many open — suggest closing tabs in browser instead of killing PIDs)
- Apps the user isn't actively working in
- Helper processes for closed apps that are still lingering
- Orphaned background processes

### SAFE TO DISABLE AT STARTUP (yellow)
- Adobe updaters (com.adobe.*)
- Google update agents (com.google.keystone.*, com.google.GoogleUpdater.*)
- Vendor telemetry / analytics agents
- App-specific helpers that aren't needed at boot

### DO NOT TOUCH (red) — NEVER recommend closing these
- Kernel and system processes (kernel_task, launchd, WindowServer, loginwindow)
- Finder, Dock, SystemUIServer, Spotlight
- Security processes (trustd, securityd, opendirectoryd)
- The current Claude process (match by PID from `$$` or parent)
- The user's active terminal session
- Any process with "Security" or "Keychain" in the name
- Processes owned by root (unless clearly a third-party daemon)

### WARNING ZONE (orange) — mention but don't recommend
- Processes that might be doing background work (backups, syncs)
- Apps where closing might lose unsaved state
- System extensions the user installed intentionally

## Step 3: Present Recommendations

Present findings as TWO tables:

**Table 1: Running Processes**
| Action | App/Process | Memory | CPU | Why |
|--------|------------|--------|-----|-----|
| CLOSE | ... | ... | ... | ... |
| WARN | ... | ... | ... | ... |
| KEEP | ... | ... | ... | ... |

**Table 2: Startup Items**
| Action | Label | Loaded | Why |
|--------|-------|--------|-----|
| DISABLE | ... | ... | ... |
| KEEP | ... | ... | ... |

Include a summary line: "Closing X items would free ~Y MB. Disabling Z startup items would reduce boot overhead."

## Step 4: Get Approval

Ask: "Which items would you like me to act on? You can say:
- 'all safe' — close/disable everything marked SAFE
- Specific items by name
- 'none' — just wanted the report"

**NEVER act without explicit approval.**

## Step 5: Execute Approved Actions

### Closing GUI apps (preferred — graceful quit):
```bash
osascript -e 'tell application "AppName" to quit'
```

### Closing non-GUI processes:
```bash
kill -15 <PID>   # SIGTERM first (graceful)
sleep 2
# Only if still running:
kill -9 <PID>    # SIGKILL as last resort
```

### Disabling launch agents:
```bash
# Unload from current session
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/<plist-file>

# Prevent future loading (adds Disabled key)
launchctl disable gui/$(id -u)/<label>
```

**Always show the re-enable command after disabling:**
```bash
# To re-enable later:
launchctl enable gui/$(id -u)/<label>
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/<plist-file>
```

### For system-level agents (/Library/LaunchAgents) — requires sudo:
```bash
sudo launchctl bootout system/<label>
```
Warn the user this requires admin password and explain impact.

## Step 6: Report Results

After executing, run a quick memory check:
```bash
memory_pressure | tail -1
```

Report: "Done. Closed X processes, disabled Y startup items. Memory freed: ~Z MB. Memory pressure is now: ..."

## Safety Rules

1. **NEVER kill without explicit user approval**
2. **NEVER touch system processes** (see DO NOT TOUCH list)
3. **Graceful quit before force kill** — always try `osascript quit` or `kill -15` first
4. **For Chrome**: recommend the user close tabs in the browser rather than killing renderer PIDs (killing renderers can crash Chrome)
5. **Always show undo commands** when disabling startup items
6. **Skip this Claude process** — identify it by checking `$PPID` lineage
7. **When in doubt, categorize as WARNING** — never auto-categorize as SAFE
