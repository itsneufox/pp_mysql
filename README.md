# pp_mysql

MySQL queries that wait for their result, without blocking the server. The code that uses the result goes right below the query, instead of in a separate callback.

```pawn
#include <pp_mysql>

stock LoadMoney(playerid, accountid)
{
    new query[128], money;
    new length = mysql_format(db, query, sizeof query, "SELECT `money` FROM `accounts` WHERE `id` = %d", accountid);
    if (length <= 0 || length >= sizeof query) return;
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

## SQL injection

pp_mysql sends your query exactly as you built it. These rules keep player input from changing it:

* Build queries with `mysql_format`. Put text in single quotes with `'%e'`, and use `%d` or `%f` for numbers. `%e` doesn't protect a value without quotes, such as `WHERE id = %e` or `LIMIT %e`
* Don't use `%e` of PawnPlus' `str_format` for SQL. It doesn't know the connection's charset and settings, so it can be bypassed, for example with the gbk charset or `NO_BACKSLASH_ESCAPES`
* Set the charset only with `mysql_set_charset`, and check that it returns `1`. Use `"utf8mb4"`, because `"utf8"` can fail. A `SET NAMES` query or a charset forced by the server makes `%e` escape for the wrong charset
* Don't change `sql_mode` with a `SET SESSION` query: it only changes one of the plugin's connections
* Check the length that `mysql_format` returns. When the query doesn't fit, it returns 0 or at least the size of the array, and the array may hold an old or cut-off query
* Escape a value right where it goes into the query. If you cut an escaped value shorter, a `\` at its end can break the next value
* Column and table names can't be escaped. Keep them fixed in the code
* `%` and `_` in a `LIKE` value aren't escaped, so they still match anything

For PawnPlus strings, `mysql_escape_value_s` escapes a value with the connection, the same way as `%e`:

```pawn
// name is a PawnPlus string
new escaped[MAX_PLAYER_NAME * 2 + 1];
if (!mysql_escape_value_s(db, name, escaped)) return; // Doesn't fit, or isn't a normal string
await_query_s(db, str_format("SELECT `id` FROM `accounts` WHERE `name` = '%s'", escaped), playerid);
```

It returns `false`, with an empty `escaped`, when the value has a cell that is 0 or outside 1–255, or when the escaped value doesn't fit.

## Differences from pawn-plus-mysql

* `await_query`, which returns `false` for a failed query instead of stopping your code, and can check the player
* Several failing queries at the same time don't give runtime errors
* Your script doesn't need its own `OnQueryError`
* A hook that stops `OnQueryError` can't make a query wait forever

## Tests

With [pp_kit_tests](https://github.com/itsneufox/pp_kit_tests), on Linux:

```bash
python3 pp_kit_tests/run.py pp_mysql
```

This needs MariaDB to be installed. The tests start their own temporary, empty database, and never connect to another one. They only run on Linux.

## AI disclosure

AI tools assisted with parts of the code and documentation. Review the source and test the library on your own server before using it in production.

## License

[MIT](LICENSE)
