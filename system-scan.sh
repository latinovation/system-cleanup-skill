#!/bin/bash
# system-scan.sh — macOS system data gatherer for Claude Code system-cleanup skill
# Collects structured system info for Claude to analyze and recommend actions.

set +e

DIVIDER="════════════════════════════════════════════════════════════════"

# ── System Overview ──────────────────────────────────────────────────
echo "$DIVIDER"
echo "SECTION: SYSTEM OVERVIEW"
echo "$DIVIDER"

echo "Hostname: $(hostname)"
echo "macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "CPU: $(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo 'Apple Silicon')"
echo "Cores: $(sysctl -n hw.ncpu)"
echo "Uptime: $(uptime | sed 's/.*up /up /' | sed 's/, [0-9]* user.*//')"

# Memory
total_bytes=$(sysctl -n hw.memsize)
total_gb=$(echo "scale=1; $total_bytes / 1024 / 1024 / 1024" | bc)

# Get memory stats from vm_stat
page_size=$(vm_stat | head -1 | grep -o '[0-9]*')
free_pages=$(vm_stat | awk '/Pages free/ {gsub(/\./,"",$NF); print $NF}')
inactive_pages=$(vm_stat | awk '/Pages inactive/ {gsub(/\./,"",$NF); print $NF}')
active_pages=$(vm_stat | awk '/Pages active/ {gsub(/\./,"",$NF); print $NF}')
wired_pages=$(vm_stat | awk '/Pages wired down/ {gsub(/\./,"",$NF); print $NF}')
compressed_pages=$(vm_stat | awk '/Pages occupied by compressor/ {gsub(/\./,"",$NF); print $NF}')

used_bytes=$(( (active_pages + wired_pages + compressed_pages) * page_size ))
free_bytes=$(( (free_pages + inactive_pages) * page_size ))
used_gb=$(echo "scale=1; $used_bytes / 1024 / 1024 / 1024" | bc)
free_gb=$(echo "scale=1; $free_bytes / 1024 / 1024 / 1024" | bc)

echo "RAM Total: ${total_gb} GB"
echo "RAM Used: ${used_gb} GB"
echo "RAM Free: ${free_gb} GB"

# Memory pressure
pressure=$(memory_pressure 2>/dev/null | tail -1 | grep -o '[0-9]*%' || echo "unknown")
echo "Memory Pressure: free=$pressure"

# Swap
swap_used=$(sysctl -n vm.swapusage 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="used") print $(i+2)}' || echo "unknown")
echo "Swap Used: $swap_used"

# ── Top Processes by Memory ─────────────────────────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: TOP 30 PROCESSES BY MEMORY"
echo "$DIVIDER"
printf "%-7s %-6s %-6s %-10s %s\n" "PID" "%MEM" "%CPU" "RSS_MB" "COMMAND"
echo "---------------------------------------------------------------"
ps aux -m | tail -n +2 | head -30 | while read -r user pid cpu mem vsz rss tt stat started time command; do
    rss_mb=$(echo "scale=1; $rss / 1024" | bc)
    # Extract just the app/process name from the full path
    cmd_name=$(echo "$command" | sed 's|.*/||' | cut -c1-60)
    printf "%-7s %-6s %-6s %-10s %s\n" "$pid" "$mem" "$cpu" "$rss_mb" "$cmd_name"
done

# ── Top Processes by CPU ────────────────────────────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: TOP 15 PROCESSES BY CPU"
echo "$DIVIDER"
printf "%-7s %-6s %-6s %-10s %s\n" "PID" "%CPU" "%MEM" "RSS_MB" "COMMAND"
echo "---------------------------------------------------------------"
ps aux -r | tail -n +2 | head -15 | while read -r user pid cpu mem vsz rss tt stat started time command; do
    rss_mb=$(echo "scale=1; $rss / 1024" | bc)
    cmd_name=$(echo "$command" | sed 's|.*/||' | cut -c1-60)
    printf "%-7s %-6s %-6s %-10s %s\n" "$pid" "$cpu" "$mem" "$rss_mb" "$cmd_name"
done

# ── Chrome Tab Audit ────────────────────────────────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: CHROME TAB AUDIT"
echo "$DIVIDER"
chrome_count=$(ps aux | grep "Google Chrome Helper (Renderer)" | grep -v grep | wc -l | tr -d ' ')
if [ "$chrome_count" -gt 0 ]; then
    chrome_rss_total=$(ps aux | grep "Google Chrome Helper (Renderer)" | grep -v grep | awk '{sum+=$6} END {printf "%.0f", sum/1024}')
    echo "Chrome Renderer Processes: $chrome_count"
    echo "Chrome Renderer Total Memory: ${chrome_rss_total} MB"
    echo ""
    echo "Chrome Renderer Breakdown (by memory):"
    printf "%-7s %-10s\n" "PID" "RSS_MB"
    echo "-------------------"
    ps aux | grep "Google Chrome Helper (Renderer)" | grep -v grep | sort -k6 -rn | while read -r user pid cpu mem vsz rss rest; do
        rss_mb=$(echo "scale=1; $rss / 1024" | bc)
        printf "%-7s %-10s\n" "$pid" "$rss_mb"
    done
else
    echo "Chrome is not running."
fi

# ── Zombie / Hung Processes ─────────────────────────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: ZOMBIE AND HUNG PROCESSES"
echo "$DIVIDER"
zombies=$(ps aux | awk '$8 ~ /Z/ {print}')
if [ -n "$zombies" ]; then
    echo "Zombie Processes Found:"
    echo "$zombies"
else
    echo "No zombie processes found."
fi

# ── User Launch Agents ──────────────────────────────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: USER LAUNCH AGENTS (~//Library/LaunchAgents)"
echo "$DIVIDER"
if [ -d "$HOME/Library/LaunchAgents" ]; then
    for plist in "$HOME/Library/LaunchAgents"/*.plist; do
        [ -f "$plist" ] || continue
        label=$(/usr/libexec/PlistBuddy -c "Print :Label" "$plist" 2>/dev/null || basename "$plist" .plist)
        disabled=$(/usr/libexec/PlistBuddy -c "Print :Disabled" "$plist" 2>/dev/null || echo "false")
        run_at_load=$(/usr/libexec/PlistBuddy -c "Print :RunAtLoad" "$plist" 2>/dev/null || echo "unknown")
        program=$(/usr/libexec/PlistBuddy -c "Print :Program" "$plist" 2>/dev/null || \
                  /usr/libexec/PlistBuddy -c "Print :ProgramArguments:0" "$plist" 2>/dev/null || echo "unknown")
        # Check if currently loaded
        loaded="no"
        if launchctl list "$label" &>/dev/null; then
            loaded="yes"
        fi
        echo "- Label: $label"
        echo "  File: $(basename "$plist")"
        echo "  Disabled: $disabled | RunAtLoad: $run_at_load | Loaded: $loaded"
        echo "  Program: $(echo "$program" | sed 's|.*/||')"
        echo ""
    done
else
    echo "No user LaunchAgents directory found."
fi

# ── System Launch Agents (non-Apple) ────────────────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: THIRD-PARTY SYSTEM LAUNCH AGENTS (/Library/LaunchAgents)"
echo "$DIVIDER"
if [ -d "/Library/LaunchAgents" ]; then
    for plist in /Library/LaunchAgents/*.plist; do
        [ -f "$plist" ] || continue
        label=$(/usr/libexec/PlistBuddy -c "Print :Label" "$plist" 2>/dev/null || basename "$plist" .plist)
        # Skip Apple-own agents
        [[ "$label" == com.apple.* ]] && continue
        disabled=$(/usr/libexec/PlistBuddy -c "Print :Disabled" "$plist" 2>/dev/null || echo "false")
        run_at_load=$(/usr/libexec/PlistBuddy -c "Print :RunAtLoad" "$plist" 2>/dev/null || echo "unknown")
        program=$(/usr/libexec/PlistBuddy -c "Print :Program" "$plist" 2>/dev/null || \
                  /usr/libexec/PlistBuddy -c "Print :ProgramArguments:0" "$plist" 2>/dev/null || echo "unknown")
        loaded="no"
        if launchctl list "$label" &>/dev/null; then
            loaded="yes"
        fi
        echo "- Label: $label"
        echo "  File: $(basename "$plist")"
        echo "  Disabled: $disabled | RunAtLoad: $run_at_load | Loaded: $loaded"
        echo "  Program: $(echo "$program" | sed 's|.*/||')"
        echo ""
    done
else
    echo "No system LaunchAgents directory found."
fi

# ── Login Items (GUI apps that open at login) ───────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: LOGIN ITEMS (GUI apps)"
echo "$DIVIDER"
login_items=$(osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null || echo "Could not retrieve login items")
echo "$login_items"

# ── Currently Running GUI Apps ──────────────────────────────────────
echo ""
echo "$DIVIDER"
echo "SECTION: RUNNING GUI APPS"
echo "$DIVIDER"
osascript -e 'tell application "System Events" to get name of every process whose background only is false' 2>/dev/null | tr ',' '\n' | sed 's/^ //' | sort || echo "Could not retrieve running apps"

echo ""
echo "$DIVIDER"
echo "SCAN COMPLETE"
echo "$DIVIDER"
