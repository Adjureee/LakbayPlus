import asyncio
from logging.config import fileConfig

from alembic import context
from sqlalchemy import pool
from sqlalchemy.engine import Connection
from sqlalchemy.ext.asyncio import async_engine_from_config

from app.core.config import get_settings
from app.db.base import Base, import_model_modules


config = context.config

if config.config_file_name is not None:
    # Keep loggers the app already made working when migrations run in-process (tests).
    fileConfig(config.config_file_name, disable_existing_loggers=False)

settings = get_settings()

config.set_main_option("sqlalchemy.url", settings.sqlalchemy_database_url)

import_model_modules()

target_metadata = Base.metadata

POSTGIS_MANAGED_OBJECTS = {
    "geography_columns",
    "geometry_columns",
    "spatial_ref_sys",
}


def include_object(object_, name, type_, reflected, compare_to) -> bool:
    if reflected and type_ == "table" and name in POSTGIS_MANAGED_OBJECTS:
        return False

    return True


def run_migrations_offline() -> None:
    context.configure(
        url=settings.sqlalchemy_database_url,
        target_metadata=target_metadata,
        include_object=include_object,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
        compare_type=True,
        compare_server_default=True,
    )

    with context.begin_transaction():
        context.run_migrations()


def do_run_migrations(connection: Connection) -> None:
    context.configure(
        connection=connection,
        target_metadata=target_metadata,
        include_object=include_object,
        compare_type=True,
        compare_server_default=True,
    )

    with context.begin_transaction():
        context.run_migrations()


async def run_async_migrations() -> None:
    configuration = config.get_section(config.config_ini_section, {})
    configuration["sqlalchemy.url"] = settings.sqlalchemy_database_url

    connectable = async_engine_from_config(
        configuration,
        prefix="sqlalchemy.",
        poolclass=pool.NullPool,
    )

    async with connectable.connect() as connection:
        await connection.run_sync(do_run_migrations)

    await connectable.dispose()


if context.is_offline_mode():
    run_migrations_offline()
else:
    asyncio.run(run_async_migrations())
