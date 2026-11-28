"""Configuração lida de variáveis de ambiente (ou de um arquivo .env)."""
import os

from dotenv import load_dotenv

load_dotenv()


class Config:
    SECRET_KEY = os.getenv("DECOLAE_SECRET_KEY", "troque-esta-chave-em-producao")

    DB_HOST = os.getenv("DECOLAE_DB_HOST", "127.0.0.1")
    DB_PORT = int(os.getenv("DECOLAE_DB_PORT", "3306"))
    DB_USER = os.getenv("DECOLAE_DB_USER", "decolae_app")
    DB_PASSWORD = os.getenv("DECOLAE_DB_PASSWORD", "decolae_app_senha")
    DB_NAME = os.getenv("DECOLAE_DB_NAME", "decolae")

    # Botões de entrada rápida na tela de login (contas criadas por povoar.py).
    DEMO_ATIVO = os.getenv("DECOLAE_DEMO", "1") == "1"
    CONTAS_DEMO = {
        "Cliente": "maria@exemplo.com",
        "Gerente": "gerente@decolae.com.br",
        "Administrador": "admin@decolae.com.br",
    }

    # Prazo de pagamento definido pela RN22 (usado só para exibição; quem decide é o banco).
    PRAZO_PAGAMENTO_MIN = 15
