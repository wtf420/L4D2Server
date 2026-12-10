#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <left4dhooks>   // needed for L4D_RespawnPlayer

#define TEAM_SURVIVOR  2

#define PLUGIN_NAME "[L4D1/2] Custom helper menu"
#define PLUGIN_AUTHOR "SauceMaster"
#define PLUGIN_DESC "A helper menu to help with stuff."
#define PLUGIN_VERSION "1.0"
#define PLUGIN_URL ""

public Plugin myinfo =
{
	name = PLUGIN_NAME,
	author = PLUGIN_AUTHOR,
	description = PLUGIN_DESC,
	version = PLUGIN_VERSION,
	url = PLUGIN_URL
}

float g_DeathPos[MAXPLAYERS + 1][3];
bool  g_HasDeathPos[MAXPLAYERS + 1];
float g_DeathTime[MAXPLAYERS + 1];
ConVar g_cvRespawnDelay;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    if (GetEngineVersion() != Engine_Left4Dead2)
    {
        strcopy(error, err_max, "This plugin only works on Left 4 Dead 2.");
        return APLRes_SilentFailure;
    }
    return APLRes_Success;
}

public void OnPluginStart()
{
    // Typing !chaos_help in chat triggers sm_chaos_help
    RegConsoleCmd("sm_chaos_menu", Cmd_ChaosHelp, "Open the chaos menu");

    g_cvRespawnDelay = CreateConVar("chaos_respawn_delay", "10.0", "Seconds a dead player must wait before using the respawn option (admins bypass this).", FCVAR_NOTIFY, true, 0.0);
    AutoExecConfig(true, "chaos_menu");


    HookEvent("player_death", Event_PlayerDeath);
    HookEvent("player_spawn", Event_PlayerSpawn);
}

public void OnClientDisconnect(int client)
{
    g_HasDeathPos[client] = false;
}

/* ------------------------------------------------------------------ */
/*  Events: remember where a player died so we can find the nearest     */
/*  teammate to that spot when they respawn                             */
/* ------------------------------------------------------------------ */

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int victim = GetClientOfUserId(event.GetInt("userid"));
    if (victim < 1 || !IsClientInGame(victim))
        return;

    GetClientAbsOrigin(victim, g_DeathPos[victim]);
    g_HasDeathPos[victim] = true;
    g_DeathTime[victim] = GetGameTime();
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0)
        g_HasDeathPos[client] = false;
}

/* ------------------------------------------------------------------ */
/*  Menu                                                                */
/* ------------------------------------------------------------------ */

// Override "sm_chaos_admin" in admin_overrides.cfg to change who counts as admin
bool IsChaosAdmin(int client)
{
    return CheckCommandAccess(client, "sm_chaos_admin", ADMFLAG_CHEATS, true);
}

public Action Cmd_ChaosHelp(int client, int args)
{
    if (client < 1 || !IsClientInGame(client))
    {
        ReplyToCommand(client, "[Chaos] This command can only be used in game.");
        return Plugin_Handled;
    }

    ShowChaosMenu(client);
    return Plugin_Handled;
}

void ShowChaosMenu(int client)
{
    Menu menu = new Menu(MenuHandler_Chaos);
    menu.SetTitle("Chaos Menu");

    // Admin-only entries are not added at all for non-admins
    if (IsChaosAdmin(client))
    {
        menu.AddItem("tp_all",     "Teleport all players to host");
        menu.AddItem("noclip_on",  "Noclip ON for all");
        menu.AddItem("noclip_off", "Noclip OFF for all");
    }

    menu.AddItem("respawn",    "Respawn me at nearest player");
    menu.AddItem("tp_nearest", "Teleport me to nearest player");

    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_Chaos(Menu menu, MenuAction action, int client, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            char info[32];
            menu.GetItem(param2, info, sizeof(info));

            bool isAdminItem = StrEqual(info, "tp_all")
                            || StrEqual(info, "noclip_on")
                            || StrEqual(info, "noclip_off");

            // Re-check access on selection, never trust the menu alone
            if (isAdminItem && !IsChaosAdmin(client))
            {
                PrintToChat(client, "[Chaos] You do not have access to that option.");
                return 0;
            }

            if (StrEqual(info, "tp_all"))          Action_TeleportAllToHost(client);
            else if (StrEqual(info, "noclip_on"))  Action_SetNoclipAll(client, true);
            else if (StrEqual(info, "noclip_off")) Action_SetNoclipAll(client, false);
            else if (StrEqual(info, "respawn"))    Action_RespawnAtNearest(client);
            else if (StrEqual(info, "tp_nearest")) Action_TeleportToNearest(client);

            // Reopen the menu so several actions can be used in a row
            if (IsClientInGame(client))
                ShowChaosMenu(client);
        }
        case MenuAction_End:
        {
            delete menu;
        }
    }
    return 0;
}

/* ------------------------------------------------------------------ */
/*  Actions                                                             */
/* ------------------------------------------------------------------ */

void Action_TeleportAllToHost(int admin)
{
    float origin[3];
    GetClientAbsOrigin(admin, origin);

    int count = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == admin || !IsClientInGame(i) || !IsPlayerAlive(i))
            continue;

        // Spread players on rings around the host so nobody is stuck inside each other
        float angle  = DegToRad(60.0 * float(count % 6));
        float radius = 50.0 + 30.0 * float(count / 6);

        float pos[3];
        pos[0] = origin[0] + Cosine(angle) * radius;
        pos[1] = origin[1] + Sine(angle) * radius;
        pos[2] = origin[2] + 5.0;

        TeleportPlayer(i, pos);
        count++;
    }

    PrintToChatAll("[Chaos] %N teleported %d player(s) to %N.", admin, count, admin);
}

void Action_SetNoclipAll(int admin, bool enable)
{
    int count = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || !IsPlayerAlive(i))
            continue;

        SetEntityMoveType(i, enable ? MOVETYPE_NOCLIP : MOVETYPE_WALK);
        count++;
    }

    PrintToChatAll("[Chaos] %N turned noclip %s for %d player(s).", admin, enable ? "ON" : "OFF", count);
}

void Action_RespawnAtNearest(int client)
{
    if (GetClientTeam(client) != TEAM_SURVIVOR)
    {
        PrintToChat(client, "[Chaos] Only survivors can be respawned this way.");
        return;
    }
    if (IsPlayerAlive(client))
    {
        PrintToChat(client, "[Chaos] You are already alive.");
        return;
    }

    if (!IsChaosAdmin(client) && g_HasDeathPos[client])
    {
        float remaining = g_cvRespawnDelay.FloatValue - (GetGameTime() - g_DeathTime[client]);
        if (remaining > 0.0)
        {
            PrintToChat(client, "[Chaos] You must wait %d more second(s) before respawning.", RoundToCeil(remaining));
            return;
        }
    }
    // Measure from where you died if we know it, otherwise from your current origin
    float from[3];
    if (g_HasDeathPos[client])
        from = g_DeathPos[client];
    else
        GetClientAbsOrigin(client, from);

    float target[3];
    if (FindNearestAliveSurvivor(client, from, target) == 0)
    {
        PrintToChat(client, "[Chaos] No living survivor to respawn next to.");
        return;
    }

    L4D_RespawnPlayer(client);

    // Teleport a moment later, the respawn places the player at the default spawn first
    DataPack dp = new DataPack();
    dp.WriteCell(GetClientUserId(client));
    dp.WriteFloatArray(target, 3);
	RequestFrame(TeleportAfterRespawn, dp);

    PrintToChat(client, "[Chaos] Respawning you at the nearest player.");
}

void TeleportAfterRespawn(DataPack dp)
{
    dp.Reset();
    int client = GetClientOfUserId(dp.ReadCell());

    float pos[3];
    pos[0] = dp.ReadFloat();
    pos[1] = dp.ReadFloat();
    pos[2] = dp.ReadFloat();

    if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
        TeleportPlayer(client, pos);
}

void Action_TeleportToNearest(int client)
{
    if (!IsPlayerAlive(client))
    {
        PrintToChat(client, "[Chaos] You must be alive to teleport.");
        return;
    }

    float from[3];
    GetClientAbsOrigin(client, from);

    float target[3];
    if (FindNearestAliveSurvivor(client, from, target) == 0)
    {
        PrintToChat(client, "[Chaos] No other living survivor found.");
        return;
    }

    TeleportPlayer(client, target);
    PrintToChat(client, "[Chaos] Teleported to the nearest player.");
}

/* ------------------------------------------------------------------ */
/*  Helpers                                                             */
/* ------------------------------------------------------------------ */

// Returns the nearest living survivor (other than `exclude`) to `from`,
// writes their position (slightly raised) to `outPos`. Returns 0 if none.
int FindNearestAliveSurvivor(int exclude, const float from[3], float outPos[3])
{
    int   best     = 0;
    float bestDist = -1.0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == exclude || !IsClientInGame(i) || !IsPlayerAlive(i))
            continue;
        if (GetClientTeam(i) != TEAM_SURVIVOR)
            continue;

        float pos[3];
        GetClientAbsOrigin(i, pos);

        float dist = GetVectorDistance(from, pos);
        if (bestDist < 0.0 || dist < bestDist)
        {
            bestDist = dist;
            best     = i;
            outPos   = pos;
        }
    }

    if (best != 0)
        outPos[2] += 5.0;

    return best;
}

void TeleportPlayer(int client, const float pos[3])
{
    float vel[3] = {0.0, 0.0, 0.0};
    TeleportEntity(client, pos, NULL_VECTOR, vel);
}
