# Wristband

A concert log: record the shows you went to, rank the tours against each other,
keep a history worth looking back at.

So far this repo holds the database schema, the kill switch, and their tests.
`docs/ARCHITECTURE.md` says how the whole thing is meant to fit together and who
builds what.

## Set up

You need Postgres 16, [dbmate](https://github.com/amacneil/dbmate) and
[uv](https://docs.astral.sh/uv/).

```bash
cp .env.example .env        # then edit the two URLs if yours differ
createdb wristband
dbmate up                   # applies db/migrations
```

## Run the tests

```bash
cd backend
uv sync
uv run pytest
```

The tests create and drop their own databases on the server named by
`WRISTBAND_ADMIN_DSN`. They never touch the `wristband` database.

## Change the schema

```bash
dbmate new add_something    # creates a timestamped file in db/migrations
```

Write the change under `-- migrate:up` and its undo under `-- migrate:down`,
then raise `MIGRATION_COUNT` in `backend/tests/test_migrations.py`. That test
applies every migration, undoes it, and applies it again.
