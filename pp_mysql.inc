// pp_mysql - MySQL queries that wait for their result, using PawnPlus.
// https://github.com/itsneufox/pp_mysql
//
// Based on pawn-plus-mysql by AGraber: https://github.com/AGraber/pawn-plus-mysql

#if defined _INC_pp_mysql_included
	#endinput
#endif
#define _INC_pp_mysql_included

#include <open.mp>
#include <a_mysql>
#include <PawnPlus>

#if !defined MYSQL_ASYNC_DEFAULT_PARALLEL
	#define MYSQL_ASYNC_DEFAULT_PARALLEL false
#endif

// The natives of the MySQL plugin, for PawnPlus strings.
native Cache:mysql_query_s(MySQL:handle, ConstAmxString:query, bool:use_cache = true) = mysql_query;
native mysql_tquery_s(MySQL:handle, ConstAmxString:query, const callback[] = "", const format[] = "", {MySQL,Float,_}:...) = mysql_tquery;
native mysql_pquery_s(MySQL:handle, ConstAmxString:query, const callback[] = "", const format[] = "", {MySQL,Float,_}:...) = mysql_pquery;

// Changes whenever somebody joins or leaves, to recognise a new player with the same id.
static stock PP_MySQLSession[MAX_PLAYERS];

static stock PP_MySQLCallback(const callback[], const handler[])
{
	if (!pawn_public_exists(callback)) pawn_create_callback(callback, expr_const(1));
	// First, because another handler can stop the callback.
	pawn_register_callback(callback, handler, handler_add_first);
}

forward _pp@on_init@PPMySQL();
public _pp@on_init@PPMySQL()
{
	PP_MySQLCallback("OnPlayerConnect", "PP_MySQLConnect");
	PP_MySQLCallback("OnPlayerDisconnect", "PP_MySQLDisconnect");
	PP_MySQLCallback("OnQueryError", "PP_MySQLError");
	return 1;
}

forward PP_MySQLConnect(playerid);
public PP_MySQLConnect(playerid)
{
	PP_MySQLSession[playerid]++;
	return 0;
}

forward PP_MySQLDisconnect(playerid, reason);
public PP_MySQLDisconnect(playerid, reason)
{
	PP_MySQLSession[playerid]++;
	return 0;
}

// The name of the callback contains the handle of the task. OnQueryError gets the same name,
// and that is how it knows which query failed.
forward PP_MySQLDone(Handle:taskHandle);
public PP_MySQLDone(Handle:taskHandle)
{
	// The waiting code continues inside this call, while the result of the query is active.
	if (handle_linked(taskHandle)) task_set_result(Task:handle_get(taskHandle), true);
	handle_release(taskHandle);
	return 1;
}

forward PP_MySQLError(errorid, const error[], callback[], const query[], handle);
public PP_MySQLError(errorid, const error[], callback[], const query[], handle)
{
	new Handle:taskHandle, name[3];
	if (!amx_try_decode_value(callback, taskHandle)) return 0;
	// Another library could also put a value in the name.
	name = amx_encode_value_public_name("PP_MySQLDone", taskHandle);
	if (strcmp(callback, name)) return 0;

	// The name is unreadable. Replace it for every OnQueryError after this one, for their logs.
	strcopy(callback, "await_query", strlen(callback) + 1);

	if (handle_linked(taskHandle)) task_set_error(Task:handle_get(taskHandle), amx_err_exit);
	handle_release(taskHandle);
	return 0;
}

// Returns a task that is done when the query is done, or faulted when it failed.
stock Task:mysql_aquery_s(MySQL:handle, ConstAmxString:query, bool:parallel = MYSQL_ASYNC_DEFAULT_PARALLEL)
{
	new Task:task = task_new(), Handle:taskHandle = handle_new(task, .weak = true), name[3];
	name = amx_encode_value_public_name("PP_MySQLDone", taskHandle);

	// Keep the handle until the query is done.
	handle_acquire(taskHandle);
	new sent;
	if (parallel) sent = mysql_pquery_s(handle, query, name, "d", _:taskHandle);
	else sent = mysql_tquery_s(handle, query, name, "d", _:taskHandle);
	if (!sent)
	{
		handle_release(taskHandle);
		task_set_error_ms(task, amx_err_exit, 0);
	}
	return task;
}

stock Task:mysql_aquery(MySQL:handle, const query[], bool:parallel = MYSQL_ASYNC_DEFAULT_PARALLEL)
{
	return mysql_aquery_s(handle, str_new(query), parallel);
}

// Runs a query and waits for it, without blocking the server.
// true: the query worked, and its result is active.
// false: it failed, or the player isn't connected anymore.
stock bool:await_query_s(MySQL:handle, ConstAmxString:query, playerid = INVALID_PLAYER_ID, bool:parallel = MYSQL_ASYNC_DEFAULT_PARALLEL)
{
	new session;
	if (playerid != INVALID_PLAYER_ID)
	{
		if (!IsPlayerConnected(playerid)) return false;
		session = PP_MySQLSession[playerid];
	}
	if (task_wait(mysql_aquery_s(handle, query, parallel)) != task_state_completed) return false;
	return playerid == INVALID_PLAYER_ID || (IsPlayerConnected(playerid) && PP_MySQLSession[playerid] == session);
}

stock bool:await_query(MySQL:handle, const query[], playerid = INVALID_PLAYER_ID, bool:parallel = MYSQL_ASYNC_DEFAULT_PARALLEL)
{
	return await_query_s(handle, str_new(query), playerid, parallel);
}
