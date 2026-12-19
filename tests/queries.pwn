// Run by run.py, which starts a temporary database and passes its port as TEST_PORT.
#define PP_SYNTAX_AWAIT
#include <open.mp>
#include <pp_mysql>

#define QUERIES 400
#define TIMEOUT 200

new MySQL:db, MySQL:other, failures, finished, expected, step, ticks;
new npc = INVALID_PLAYER_ID, connectResult, disconnectResult, plainDone, bool:stopErrors;

main() {}

stock Check(bool:condition, const description[], value = 0)
{
    if (condition) return;
    failures++;
    printf("FAIL: %s (%d)", description, value);
}

stock MySQL:Connect()
{
    new MySQLOpt:options = mysql_init_options();
    mysql_set_option(options, SERVER_PORT, TEST_PORT);
    mysql_set_option(options, POOL_SIZE, 4);
    return mysql_connect("127.0.0.1", "pp_mysql", "isolated-test-only", "pp_mysql", options);
}

stock Value()
{
    new value = -1;
    cache_get_value_index_int(0, 0, value);
    return value;
}

// Stops OnQueryError before the script's own one, like a hook can do.
forward StopError(&ret, errorid, const error[], const callback[], const query[], handle);
public StopError(&ret, errorid, const error[], const callback[], const query[], handle)
{
    Check(!strcmp(callback, "await_query") || !strcmp(callback, "PlainDone"), "a readable name in another handler");
    return stopErrors;
}

public OnGameModeInit()
{
    pawn_register_callback("OnQueryError", "StopError", handler_return);
    db = Connect();
    other = Connect();
    Check(mysql_errno(db) == 0 && mysql_errno(other) == 0, "connected to the database", mysql_errno(db));
    mysql_query(db, "CREATE OR REPLACE TABLE test (id INT PRIMARY KEY AUTO_INCREMENT, value INT UNIQUE)", false);
    SetTimer("Step", 50, true);
    return 1;
}

#if defined TEST_OWN_ERROR
new plainErrors;

public OnQueryError(errorid, const error[], const callback[], const query[], MySQL:handle)
{
    if (!strcmp(callback, "PlainDone")) plainErrors++;
    else Check(!strcmp(callback, "await_query"), "a readable name in OnQueryError");
    return 1;
}
#endif

stock bool:RoundTrip(const value[])
{
    new escaped[64], query[128], result[64], hex[64], length;
    static const digits[] = "0123456789ABCDEF";
    if (!mysql_escape_value_s(db, str_new(value), escaped)) return false;
    format(query, sizeof query, "SELECT HEX(CONVERT('%s' USING binary))", escaped);
    if (!await_query(db, query)) return false;
    cache_get_value_index(0, 0, result);
    for (new i; value[i]; i++)
    {
        hex[length++] = digits[(value[i] >> 4) & 0xF];
        hex[length++] = digits[value[i] & 0xF];
    }
    return !strcmp(result, hex);
}

forward Basics();
public Basics()
{
    new escaped[5], wide[] = {300, 0}, embedded[] = {65, 0, 66};
    Check(mysql_escape_value_s(db, str_new("abcd"), escaped) && !strcmp(escaped, "abcd"), "exact fit");
    Check(!mysql_escape_value_s(db, str_new("a'b'"), escaped) && !escaped[0], "escape overflow");
    Check(!mysql_escape_value_s(db, str_new(wide), escaped) && !escaped[0], "non-byte cell");
    Check(!mysql_escape_value_s(db, str_new_arr(embedded), escaped) && !escaped[0], "embedded zero");
    Check(mysql_escape_value_s(db, str_new(""), escaped) && !escaped[0], "empty value");
    Check(RoundTrip("a'b\\c\"d"), "an escaped value comes back unchanged");
    new charset[32];
    mysql_get_charset(charset, sizeof charset, db);
    Check(mysql_set_charset("gbk", db) != 0, "set the gbk charset");
    Check(RoundTrip("\xBF;' OR 1=1 -- "), "a gbk lead byte in front of a quote");
    Check(mysql_set_charset(charset, db) != 0, "restore the charset");
    Check(await_query(db, "SELECT 42"), "a query works");
    Check(Value() == 42, "the result is active", Value());
    Check(!await_query(db, "this is not SQL"), "a wrong query returns false");
    Check(await_query(db, "SELECT 43") && Value() == 43, "the next query works after a wrong one");

    Check(await_query(db, "INSERT INTO test (value) VALUES (7)"), "insert");
    Check(cache_insert_id() == 1 && cache_affected_rows() == 1, "insert id and affected rows");
    Check(!await_query(db, "INSERT INTO test (value) VALUES (7)"), "a duplicate returns false");
    Check(await_query(db, "SELECT value FROM test WHERE id = 999"), "no rows is not an error");
    Check(cache_num_rows() == 0, "no rows");

    // A function in between also waits.
    Check(Doubled(21) == 42, "a function that returns a result");

    Check(await_query_s(db, str_format("SELECT %d", 44)) && Value() == 44, "a PawnPlus string", Value());
    Check(!await_query_s(db, str_new("wrong")), "a wrong query in a PawnPlus string");
    await mysql_aquery(db, "SELECT 45");
    Check(Value() == 45, "await mysql_aquery", Value());
    await mysql_aquery_s(db, str_format("SELECT %d", 46), true);
    Check(Value() == 46, "await mysql_aquery_s", Value());
    Check(task_wait(mysql_aquery(db, "wrong")) == task_state_faulted, "a wrong query faults the task");
    Check(task_wait(mysql_aquery(MySQL:99, "SELECT 1")) == task_state_faulted, "a wrong connection faults the task");
    new Cache:cache = mysql_query_s(db, str_format("SELECT %d", 47));
    Check(Value() == 47, "mysql_query_s", Value());
    cache_delete(cache);

    Check(!await_query(MySQL:99, "SELECT 1"), "a wrong connection returns false");
    Check(!await_query(db, "SELECT 1", 5), "a player that isn't connected returns false");
    Check(!await_query(db, "SELECT 1", -1), "a wrong player id returns false");
    finished++;
}

stock Doubled(value)
{
    new query[32];
    format(query, sizeof query, "SELECT %d * 2", value);
    return await_query(db, query) ? Value() : -1;
}

// Every query must get its own result, also between failures and other queries.
forward One(index);
public One(index)
{
    new query[64], MySQL:handle = index % 3 ? db : other, kind = random(4), bool:parallel = index % 2 == 1;
    if (kind == 0) format(query, sizeof query, "SELECT %d FROM missing_table", index);
    else if (kind == 1) format(query, sizeof query, "SELECT %d, SLEEP(0.00%d)", index, random(5));
    else format(query, sizeof query, "SELECT %d", index);

    new bool:success = await_query(handle, query, .parallel = parallel);
    Check(success == (kind != 0), "result of its own query", index);
    if (success) Check(Value() == index, "value of its own query", index);

    format(query, sizeof query, "SELECT %d", index + 100000);
    Check(await_query(handle, query) && Value() == index + 100000, "second query", index);
    finished++;
}

forward PlainDone();
public PlainDone()
{
    plainDone++;
}

stock StartMany()
{
    for (new i; i < QUERIES; i++)
    {
        pawn_call_public("One", "i", i);
        // Queries that don't use this library.
        if (i % 5 == 0) mysql_tquery(db, "SELECT 1", "PlainDone");
        if (i % 7 == 0) mysql_tquery(db, "also not SQL", "PlainDone");
    }
}

forward WithPlayer(playerid, bool:result);
public WithPlayer(playerid, bool:result)
{
    Check(await_query(db, "SELECT SLEEP(0.4)", playerid) == result, result ? "the player stayed" : "the player left", playerid);
    finished++;
}

public OnPlayerConnect(playerid)
{
    connectResult = await_query(db, "SELECT 1", playerid) ? 1 : -1;
    return 1;
}

public OnPlayerDisconnect(playerid, reason)
{
    disconnectResult = await_query(db, "SELECT 1", playerid) ? 1 : -1;
    return 1;
}

forward Replace(old);
public Replace(old)
{
    npc = NPC_Create("Tester2");
    Check(npc == old && IsPlayerConnected(npc) && !finished, "the same id is used again during the query", npc);
}

forward BeforeClose(MySQL:handle);
public BeforeClose(MySQL:handle)
{
    Check(await_query(handle, "SELECT SLEEP(0.2)"), "a query that was sent before mysql_close");
    finished++;
}

forward Step();
public Step()
{
    if (finished < expected)
    {
        if (++ticks < TIMEOUT) return 1;
        Check(false, "waiting for a query that never continues", step);
        step = 100;
    }
    ticks = 0;
    finished = 0;
    switch (step++)
    {
        case 0: expected = 1, pawn_call_public("Basics", "");
        case 1: expected = QUERIES, StartMany();
        case 2: expected = QUERIES, stopErrors = true, StartMany();
        case 3:
        {
            stopErrors = false;
            #if defined TEST_OWN_ERROR
                // Not called in the second round, which is stopped.
                Check(plainErrors == (QUERIES + 6) / 7, "the script's own OnQueryError", plainErrors);
            #endif
            npc = NPC_Create("Tester");
            expected = 0;
        }
        case 4, 5, 6: {}
        case 7:
        {
            Check(IsPlayerConnected(npc), "NPC is connected");
            Check(connectResult == 1, "a query in OnPlayerConnect", connectResult);
            Check(plainDone == 2 * (QUERIES / 5), "other queries still work", plainDone);
            expected = 1, pawn_call_public("WithPlayer", "ii", npc, true);
        }
        case 8:
        {
            expected = 1, pawn_call_public("WithPlayer", "ii", npc, false);
            NPC_Destroy(npc);
        }
        case 9:
        {
            Check(disconnectResult == -1, "a query in OnPlayerDisconnect", disconnectResult);
            npc = NPC_Create("Tester");
            expected = 0;
        }
        case 10, 11, 12: {}
        case 13:
        {
            // Somebody else joins with the same id, while the query is running.
            expected = 1, pawn_call_public("WithPlayer", "ii", npc, false);
            NPC_Destroy(npc);
            SetTimerEx("Replace", 150, false, "i", npc);
        }
        case 14:
        {
            expected = 1, pawn_call_public("BeforeClose", "i", _:other);
            mysql_close(other);
        }
        default:
        {
            mysql_close(db);
            printf("PP_MYSQL_TEST_RESULT failures=%d", failures);
            SendRconCommand("exit");
        }
    }
    return 1;
}
