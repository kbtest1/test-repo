#!/usr/bin/env python3
"""Run a self-checking SQL file through Python's sqlite3 module and print rows.

The analytics check files are written for the sqlite3 CLI, which is not present
on every machine. Python's sqlite3 module is, and it runs the same SQL. This
runner sends each statement in the file separately, prints every result row with
`|` as the separator (the CLI default), and keeps the CLI's habit of printing a
NULL as an empty field. The last row of a check file is its `TOTAL|...` line.

Usage:
    python3 scripts/run-sqlite-check.py ../docs/analytics/retention-queries-check.sql
    python3 scripts/run-sqlite-check.py ../docs/analytics/retention-queries-check.sql /var/tmp/retention-kpi.db
"""

import sqlite3
import sys


def statements(sql):
    """Split on semicolons that are not inside a quoted string or a comment.

    Line comments are removed first, because a comment can hold an apostrophe
    ("SQLite's CLI") and that apostrophe would otherwise open a string and hide
    every semicolon after it.
    """
    out = []
    current = []
    quote = None
    index = 0
    limit = len(sql)

    while index < limit:
        char = sql[index]

        if quote:
            current.append(char)
            if char == quote:
                quote = None
            index += 1
            continue

        if char in ("'", '"'):
            quote = char
            current.append(char)
            index += 1
            continue

        if char == '-' and sql.startswith('--', index):
            while index < limit and sql[index] != '\n':
                index += 1
            current.append('\n')
            continue

        if char == ';':
            out.append(''.join(current))
            current = []
            index += 1
            continue

        current.append(char)
        index += 1

    out.append(''.join(current))

    return [part for part in out if has_sql(part)]


def has_sql(part):
    """True when a chunk holds a statement and not only comments and blanks."""
    for line in part.splitlines():
        stripped = line.strip()
        if stripped and not stripped.startswith('--'):
            return True

    return False


def main(argv):
    if len(argv) < 2:
        raise SystemExit('usage: run-sqlite-check.py <file.sql> [database]')

    sql_path = argv[1]
    db_path = argv[2] if len(argv) > 2 else ':memory:'

    with open(sql_path, encoding='utf-8') as handle:
        body = handle.read()

    connection = sqlite3.connect(db_path)

    try:
        for statement in statements(body):
            cursor = connection.execute(statement)
            if cursor.description:
                for row in cursor.fetchall():
                    print('|'.join('' if value is None else str(value) for value in row))
        connection.commit()
    finally:
        connection.close()


if __name__ == '__main__':
    main(sys.argv)
