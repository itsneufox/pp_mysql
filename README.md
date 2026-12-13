# pp_mysql

MySQL queries that wait for their result, without blocking the server. The code that uses the result goes right below the query, instead of in a separate callback.

```pawn
#include <pp_mysql>

stock LoadMoney(playerid, accountid)
{
    new query[128], money;
    mysql_format(db, query, sizeof query, "SELECT `money` FROM `accounts` WHERE `id` = %d", accountid);
    if (!await_query(db, query, playerid)) return; // It failed, or the player left

    cache_get_value_name_int(0, "money", money);
    GivePlayerMoney(playerid, money);
}
```

This is based on [pawn-plus-mysql](https://github.com/AGraber/pawn-plus-mysql) by AGraber, and has the same functions. See [below](#differences-from-pawn-plus-mysql) for what is different.

## Installation

1. Copy `pp_mysql.inc` into your include folder
2. Install [PawnPlus](https://github.com/IS4Code/PawnPlus) and the [MySQL plugin](https://github.com/pBlueG/SA-MP-MySQL) R41-4 (includes and plugins)
3. Include it: `#include <pp_mysql>`

On Linux, compile with `-Z+`.

## Functions

```pawn
bool:await_query(MySQL:handle, const query[], playerid = INVALID_PLAYER_ID, bool:parallel = false)
```

Returns `true` when the query worked. The `cache_` functions then use its result.

Returns `false` when the query failed. With a `playerid`, also when that player left in the meantime, even if somebody else already joined with the same id.

```pawn
Task:mysql_aquery(MySQL:handle, const query[], bool:parallel = false)
```

Returns a PawnPlus task, for example to wait for several queries at once. The task is faulted when the query fails: use `task_wait` to check that, because `task_await` stops the code there.

With `parallel`, the query runs like `mysql_pquery` instead of `mysql_tquery`. Define `MYSQL_ASYNC_DEFAULT_PARALLEL` as `true` before the include to make that the default.

`await_query_s`, `mysql_aquery_s`, `mysql_query_s`, `mysql_tquery_s` and `mysql_pquery_s` do the same with PawnPlus strings.

## Good to know

* The result is active until the next time your code waits for something, or until the function ends. Read what you need before that. You don't have to delete it
* Waiting also pauses the functions that called yours, up to the callback. That callback returns 0 to the server right away, so don't wait in a callback where the result matters, such as `OnPlayerText`
* Things may have changed while you waited. Check them again, for example if the player is still in the same menu
* `OnQueryError` is still called, so you can log errors there. Its `callback` is `await_query` for every query of this library

## Differences from pawn-plus-mysql

* `await_query`, which returns `false` for a failed query instead of stopping your code, and can check the player
* Several failing queries at the same time don't give runtime errors
* Your script doesn't need its own `OnQueryError`
* A hook that stops `OnQueryError` can't make a query wait forever

## Tests

```bash
python3 tests/run.py --server-root /path/to/openmp-server --include-dir /path/to/includes
```

This needs MariaDB to be installed. The tests start their own temporary, empty database, and never connect to another one. They only run on Linux.

## AI disclosure

AI tools assisted with parts of the code and documentation. Review the source and test the library on your own server before using it in production.

## License

[MIT](LICENSE)
