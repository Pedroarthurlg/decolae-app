import os
import secrets

from dotenv import load_dotenv

load_dotenv()


class Config:
    SECRET_KEY = os.getenv("DECOLAE_SECRET_KEY") or secrets.token_hex(32)
    SESSION_COOKIE_HTTPONLY = True
    SESSION_COOKIE_SAMESITE = "Lax"
    SESSION_COOKIE_SECURE = os.getenv("DECOLAE_COOKIE_SECURE", "0") == "1"

    DB_HOST = os.getenv("DECOLAE_DB_HOST", "127.0.0.1")
    DB_PORT = int(os.getenv("DECOLAE_DB_PORT", "3306"))
    DB_USER = os.getenv("DECOLAE_DB_USER", "decolae_app")
    DB_PASSWORD = os.getenv("DECOLAE_DB_PASSWORD", "decolae_app_senha")
    DB_NAME = os.getenv("DECOLAE_DB_NAME", "decolae")

    DEMO_ATIVO = os.getenv("DECOLAE_DEMO", "1") == "1"
    CONTAS_DEMO = {
        "Cliente": "maria@exemplo.com",
        "Gerente": "gerente@decolae.com.br",
        "Administrador": "admin@decolae.com.br",
    }

    PRAZO_PAGAMENTO_MIN = 15
