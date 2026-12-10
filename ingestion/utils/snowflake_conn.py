"""Snowflake connection for the ingestion scripts.

The loader logs in as the service user SVC_LOADER with key-pair authentication:
no password exists for that user. Settings come from .env (see .env.example):

    SNOWFLAKE_ACCOUNT                 account identifier, e.g. ORGNAME-ACCOUNTNAME
    SNOWFLAKE_LOADER_USER             service user (default SVC_LOADER)
    SNOWFLAKE_PRIVATE_KEY_PATH        path to the encrypted private key (.p8), outside the repo
    SNOWFLAKE_PRIVATE_KEY_PASSPHRASE  passphrase that unlocks the key
    SNOWFLAKE_WAREHOUSE               default WH_XS
"""

from __future__ import annotations

import os

import snowflake.connector
from dotenv import load_dotenv


def connect_as_loader() -> snowflake.connector.SnowflakeConnection:
    load_dotenv()
    missing = [
        v for v in ("SNOWFLAKE_ACCOUNT", "SNOWFLAKE_PRIVATE_KEY_PATH", "SNOWFLAKE_PRIVATE_KEY_PASSPHRASE")
        if not os.getenv(v)
    ]
    if missing:
        raise SystemExit(f"Missing in .env: {', '.join(missing)}")

    return snowflake.connector.connect(
        account=os.environ["SNOWFLAKE_ACCOUNT"],
        user=os.getenv("SNOWFLAKE_LOADER_USER", "SVC_LOADER"),
        authenticator="SNOWFLAKE_JWT",  # key-pair login
        private_key_file=os.environ["SNOWFLAKE_PRIVATE_KEY_PATH"],
        private_key_file_pwd=os.environ["SNOWFLAKE_PRIVATE_KEY_PASSPHRASE"],
        role="LOADER",
        warehouse=os.getenv("SNOWFLAKE_WAREHOUSE", "WH_XS"),
        session_parameters={"QUERY_TAG": "ingestion"},
    )
