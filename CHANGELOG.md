# Changelog

## Unreleased

* Features
    * `mysql_escape_value_s`, which escapes a PawnPlus string with the connection, for a value in single quotes. It returns `false` for a value that doesn't fit or has cells that aren't bytes
* Documentation
    * An "SQL injection" section in the README

## v1.0.0 - 2026/12/13

First release, based on [pawn-plus-mysql](https://github.com/AGraber/pawn-plus-mysql) v1.0.2 by AGraber.

* Features
    * `await_query` and `await_query_s`, which return `false` when the query failed or the player left
    * `OnQueryError` gets `await_query` as the callback name, instead of unreadable characters

* Fixes
    * Several failing queries at the same time gave runtime errors
    * `mysql_aquery` didn't work in a script without `OnQueryError`
    * A hook that stopped `OnQueryError` made the query wait forever
