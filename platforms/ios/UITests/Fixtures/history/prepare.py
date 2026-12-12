"""Write synthetic portable history exports to a simulator app's Documents folder."""

import argparse
import json
import sqlite3
import time
from pathlib import Path

DAY = 86_400 * 1_000_000
CHROMIUM_EPOCH = 11_644_473_600 * 1_000_000
FIREFOX_SCHEMA = """CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT);
    CREATE TABLE moz_historyvisits(place_id INTEGER, visit_date INTEGER, visit_type INTEGER);"""


def write_db(file, sql, statements):
    if file.exists():
        file.unlink()
    with sqlite3.connect(file) as database:
        database.executescript(sql)
        for statement, values in statements:
            database.execute(statement, values)


def write_fixtures(directory):
    timestamp = time.time_ns() // 1000 - 60 * 1_000_000

    def visit(url, title, date=timestamp):
        return {"url": url, "title": title, "time_usec": date}

    def safari(*visits, schema_version=1):
        return {"metadata": {"data_type": "history", "schema_version": schema_version}, "history": list(visits)}

    directory.mkdir(parents=True, exist_ok=True)
    json_files = {
        "Aven Test Portable History.json": safari(
            visit("https://history.example.test/violet", "Portable Violet Atlas"),
            visit("https://history.example.test/violet", "Older Violet Atlas", timestamp - DAY),
            visit("https://history.example.test/blue?token=private&q=public#fragment", "Sensitive Blue Title"),
            visit("https://secret:password@history.example.test/rejected", "Rejected Userinfo"),
            visit("https://history.example.test/expired", "Expired Visit", timestamp - 91 * DAY),
        ),
        "Aven Test Malformed History.json": safari(schema_version=2),
        "Aven Test Expired History.json": {
            "Browser History": [visit("https://history.example.test/expired", "Expired Visit", timestamp - 91 * DAY)]
        },
    }
    for name, document in json_files.items():
        (directory / name).write_text(json.dumps(document), encoding="utf-8")
    write_db(
        directory / "Aven Test Firefox History.sqlite",
        FIREFOX_SCHEMA,
        [
            ("INSERT INTO moz_places VALUES (1, ?, ?)", ("https://history.example.test/elm", "Copied Firefox Elm")),
            ("INSERT INTO moz_historyvisits VALUES (1, ?, 1)", (timestamp,)),
        ],
    )
    write_db(
        directory / "Aven Test Chromium History",
        """CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT, title TEXT, hidden INTEGER);
           CREATE TABLE visits(url INTEGER, visit_time INTEGER);""",
        [
            ("INSERT INTO urls VALUES (1, ?, ?, 0)", ("https://history.example.test/ash", "Copied Chromium Ash")),
            ("INSERT INTO visits VALUES (1, ?)", (timestamp + CHROMIUM_EPOCH,)),
        ],
    )
    long_path = "é" * 2500
    write_db(
        directory / "Aven Test Repeated History.sqlite",
        FIREFOX_SCHEMA,
        [
            ("INSERT INTO moz_places VALUES (1, ?, ?)", (f"https://history.example.test/{long_path}", "é" * 2048)),
            (
                """WITH RECURSIVE rows(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM rows WHERE n < 12000)
                   INSERT INTO moz_historyvisits SELECT 1, ?+n, 1 FROM rows""",
                (timestamp,),
            ),
        ],
    )
    write_db(
        directory / "Aven Test Expanded History.sqlite",
        FIREFOX_SCHEMA,
        [
            (
                """WITH RECURSIVE rows(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM rows WHERE n < 2400)
                   INSERT INTO moz_places SELECT n, 'https://history.example.test/' || n || '/' || ?, '' FROM rows""",
                (long_path,),
            ),
            ("INSERT INTO moz_historyvisits SELECT id, ?, 1 FROM moz_places", (timestamp,)),
        ],
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    write_fixtures(parser.parse_args().directory)
