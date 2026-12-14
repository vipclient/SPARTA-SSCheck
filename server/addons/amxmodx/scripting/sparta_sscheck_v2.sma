#include <amxmodx>
#include <amxmisc>

#define SAMPLES         6
#define REQUESTS        3
#define TASK_CHECK      1
#define READY_TIMEOUT   90.0
#define PLAYER_COOLDOWN 120.0
#define SERVER_COOLDOWN 10.0
#define HUD_LIFETIME    2.3

new const LOG_SUFFIX[] = "/sparta_sscheck_v2.log"

new g_hud, g_logPath[PLATFORM_MAX_PATH]
new g_target, g_userid, g_admin, g_adminUserid, g_started
new g_count, g_sent, g_codes[SAMPLES]
new bool:g_ready
new Float:g_shown, Float:g_nextCheck, Float:g_nextPlayer[MAX_PLAYERS + 1]

public plugin_init()
{
    register_plugin("SPARTA Screenshot Check", "2.0.0", "SPARTA")
    register_dictionary("common.txt")
    register_concmd("amx_sscheck", "cmdCheck", ADMIN_BAN, "<#userid>", 0)
    register_concmd("amx_sscancel", "cmdCancel", ADMIN_BAN, "", 0)
    register_clcmd("say /ssready", "cmdReady")
    register_clcmd("say_team /ssready", "cmdReady")
    register_clcmd("say /ssstop", "cmdStop")
    register_clcmd("say_team /ssstop", "cmdStop")
    register_event("DeathMsg", "onDeath", "a")

    g_hud = CreateHudSyncObj()
    new dir[PLATFORM_MAX_PATH]
    if (!get_localinfo("amxx_logs", dir, charsmax(dir))
        || strlen(dir) + sizeof LOG_SUFFIX > sizeof g_logPath)
        set_fail_state("Invalid amxx_logs path")

    formatex(g_logPath, charsmax(g_logPath), "%s%s", dir, LOG_SUFFIX)
}

public cmdCheck(id, level, cid)
{
    if (!cmd_access(id, level, cid, 2))
        return PLUGIN_HANDLED

    new arg[12]
    new len = read_argv(1, arg, charsmax(arg))
    if (read_argc() != 2 || len < 2 || len == charsmax(arg) || arg[0] != '#' || arg[1] == '0')
        return rejectCheck(id, "Usage: amx_sscheck #userid (see status)")

    for (new i = 1; i < len; i++)
    {
        if (!isdigit(arg[i]))
            return rejectCheck(id, "Invalid userid.")
    }

    // cmd_target may match a nickname containing #userid first.
    new userid = str_to_num(arg[1])
    new player = find_player_ex(FindPlayer_MatchUserId, userid)
    if (!player || is_user_bot(player) || is_user_hltv(player))
        return rejectCheck(id, "Select a connected human player.")

    if (player != id && (get_user_flags(player) & ADMIN_IMMUNITY))
        return rejectCheck(id, "Player has immunity.")

    new Float:now = get_gametime()
    if (g_target || now < g_nextCheck || now < g_nextPlayer[player])
        return rejectCheck(id, "Check active or cooldown in effect.")

    new adminUserid = id ? get_user_userid(id) : 0
    if (id && adminUserid <= 0)
        return PLUGIN_HANDLED

    new auth[MAX_AUTHID_LENGTH], adminAuth[MAX_AUTHID_LENGTH] = "SERVER", map[64]
    readAuth(player, auth, charsmax(auth))
    if (id)
        readAuth(id, adminAuth, charsmax(adminAuth))
    get_mapname(map, charsmax(map))
    sanitize(map)

    g_started = get_systime()
    g_userid = userid
    if (!writeLog("BEGIN map=%s auth=%s admin=#%d admin_auth=%s", map, auth, adminUserid, adminAuth))
        return rejectCheck(id, "Cannot write log. Check cancelled.")

    g_target = player
    g_admin = id
    g_adminUserid = adminUserid
    g_sent = g_count = 0
    g_nextPlayer[player] = now + PLAYER_COOLDOWN
    g_nextCheck = now + SERVER_COOLDOWN

    console_print(id, "[SPARTA] %d-%d | waiting for /ssready (90 s). Cancel: amx_sscancel", g_started, userid)
    client_print(player, print_chat, "[SPARTA] Optional check: record only your game, no audio. 6 marks / 3 screenshot requests.")
    client_print(player, print_chat, "[SPARTA] Once recording, type /ssready in chat while alive (90 s). Cancel: /ssstop")
    schedule(READY_TIMEOUT, "readyTimeout")
    return PLUGIN_HANDLED
}

rejectCheck(id, const message[])
{
    console_print(id, "[SPARTA] %s", message)
    return PLUGIN_HANDLED
}

public cmdReady(id)
{
    if (!g_target || id != g_target || g_ready || !canContinue())
        return PLUGIN_HANDLED

    if (!is_user_alive(id))
    {
        client_print(id, print_chat, "[SPARTA] Type /ssready when alive.")
        return PLUGIN_HANDLED
    }

    remove_task(TASK_CHECK)
    g_ready = true
    console_print(g_admin, "[SPARTA] %d-%d | player ready. Review video before reading the log.", g_started, g_userid)
    client_print(id, print_chat, "[SPARTA] Keep playing. You can cancel with /ssstop.")
    schedule(2.0, "showMark")
    return PLUGIN_HANDLED
}

public cmdStop(id)
{
    if (g_target && id == g_target && get_user_userid(id) == g_userid)
        finish("player_cancelled")
    return PLUGIN_HANDLED
}

public cmdCancel(id, level, cid)
{
    if (!cmd_access(id, level, cid, 1))
        return PLUGIN_HANDLED

    if (!g_target || (id && (id != g_admin || get_user_userid(id) != g_adminUserid)))
        return rejectCheck(id, "No active check owned by you.")

    finish("admin_cancelled")
    return PLUGIN_HANDLED
}

public readyTimeout()
{
    if (g_target && !g_ready)
        finish("timeout")
}

schedule(Float:delay, const callback[])
{
    if (!set_task(delay, callback, TASK_CHECK))
        finish("timer_failed")
}

public showMark()
{
    if (!g_ready || !canContinue())
        return

    if (g_count == SAMPLES)
    {
        finish("complete")
        return
    }

    new code = random_num(100000, 999999)
    for (new i = 0; i < g_count; i++)
    {
        if (code == g_codes[i])
        {
            code = code == 999999 ? 100000 : code + 1
            i = -1
        }
    }
    g_codes[g_count] = code
    g_shown = get_gametime()
    set_hudmessage(80, 225, 255, -1.0, 0.17, 0, 0.0, HUD_LIFETIME, 0.0, 0.0)
    if (!ShowSyncHudMsg(g_target, g_hud, "SPARTA %d-%d^n%d/%d | %d",
        g_started, g_userid, g_count + 1, SAMPLES, code))
    {
        finish("hud_failed")
        return
    }
    schedule(random_float(0.85, 1.25), "sample")
}

public sample()
{
    if (!g_ready || g_count >= SAMPLES || !canContinue())
        return

    new Float:now = get_gametime()
    if (now - g_shown >= HUD_LIFETIME)
    {
        finish("marker_expired")
        return
    }

    new pos[3]
    if (!get_user_origin(g_target, pos))
    {
        finish("no_position")
        return
    }

    // Sampling without replacement keeps exactly three requests in a full series.
    new bool:request = random_num(1, SAMPLES - g_count) <= REQUESTS - g_sent
    if (!writeLog("SAMPLE n=%d code=%d mark=%.3f game=%.3f type=%s hp=%d armor=%d xyz=%d,%d,%d",
        g_count + 1, g_codes[g_count], g_shown, now, request ? "REQUEST" : "CONTROL",
        get_user_health(g_target), get_user_armor(g_target), pos[0], pos[1], pos[2]))
    {
        finish("log_failed")
        return
    }

    if (request)
    {
        // The return value is a command length, not a client receipt.
        if (client_cmd(g_target, "snapshot") <= 0)
        {
            finish("command_failed")
            return
        }
        g_sent++
    }
    g_count++
    schedule(random_float(1.9, 2.35), "showMark")
}

bool:canContinue()
{
    if (!g_target)
        return false

    if (!is_user_connected(g_target) || get_user_userid(g_target) != g_userid)
        finish("target_unavailable")
    else if (g_ready && !is_user_alive(g_target))
        finish("player_dead")
    else if (g_admin && (!is_user_connected(g_admin) || get_user_userid(g_admin) != g_adminUserid
        || !(get_user_flags(g_admin) & ADMIN_BAN)))
        finish("admin_unavailable")
    else if (g_target != g_admin && (get_user_flags(g_target) & ADMIN_IMMUNITY))
        finish("immunity")

    return g_target != 0
}

public onDeath()
{
    if (g_ready && g_target == read_data(2))
        finish("player_dead")
}

public client_disconnected(id)
{
    g_nextPlayer[id] = 0.0
    if (g_target && (id == g_target || id == g_admin))
        finish(id == g_admin ? "admin_left" : "player_left", id)
}

public plugin_pause()
{
    if (g_target)
        finish("paused")
}

public plugin_end()
{
    if (g_target)
        finish("unloaded")
}

finish(const reason[], leaving = -1)
{
    remove_task(TASK_CHECK)
    new bool:logged = writeLog("END samples=%d sent=%d reason=%s", g_count, g_sent, reason)
    if (g_admin != leaving && (!g_admin || (is_user_connected(g_admin) && get_user_userid(g_admin) == g_adminUserid)))
        console_print(g_admin, "[SPARTA] %d-%d | %s | requests=%d | saved files unknown",
            g_started, g_userid, logged ? reason : "log_failed", g_sent)
    if (g_target != leaving && is_user_connected(g_target) && get_user_userid(g_target) == g_userid)
        client_print(g_target, print_chat, "[SPARTA] Check ended. Stop the recording. Keep original files for review.")

    g_target = 0
    g_ready = false
}

readAuth(id, auth[], len)
{
    if (!get_user_authid(id, auth, len))
        copy(auth, len, "UNKNOWN")
    sanitize(auth)
}

sanitize(value[])
{
    for (new i = 0; value[i]; i++)
    {
        if (!isalnum(value[i]) && value[i] != ':' && value[i] != '-' && value[i] != '_')
            value[i] = '_'
    }
}

bool:writeLog(const fmt[], any:...)
{
    new line[256], stamp[24]
    new len = vformat(line, charsmax(line), fmt, 2)
    if (len <= 0 || len >= charsmax(line))
        return false

    get_time("%Y-%m-%d %H:%M:%S", stamp, charsmax(stamp))
    new file = fopen(g_logPath, "at")
    if (!file)
        return false

    new written = fprintf(file, "%s check=%d-%d %s^n", stamp, g_started, g_userid, line)
    new result = fflush(file)
    fclose(file)
    return written > 0 && result == 0
}
