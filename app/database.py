from sqlalchemy import create_engine, text
from .models import Base
import logging


logger = logging.getLogger(__name__)


def db_create(config):
    default_engine = create_engine(
        f"postgresql://{config.POSTGRES_USER}:{config.POSTGRES_PASS}@{config.POSTGRES_HOST}:{config.POSTGRES_PORT}/postgres", isolation_level="AUTOCOMMIT")

    with default_engine.connect() as conn:
        # create app role
        role_exists = conn.execute(
            text(f"SELECT 1 FROM pg_roles WHERE rolname = '{config.DB_USER}'"),
        ).fetchone()
        if not role_exists:
            conn.execute(text(f"CREATE ROLE {config.DB_USER} WITH LOGIN PASSWORD '{config.DB_PASS}'"))
            logger.info(f"role '{config.DB_USER}' created successfully!")
        else:
            logger.info(f"role '{config.DB_USER}' already exists.")

        # create database
        db_exists = conn.execute(
            text(f"SELECT 1 FROM pg_database WHERE datname='{config.DB_NAME}'")
        ).fetchone()
        if not db_exists:
            conn.execute(text(f"CREATE DATABASE {config.DB_NAME} OWNER {config.DB_USER}"))
            logger.info(f"database '{config.DB_NAME}' created successfully!")
        else:
            logger.info(f"database '{config.DB_NAME}' already exists.")


def create_tables(engine):
    Base.metadata.create_all(engine)

