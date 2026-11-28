"""Inicia o servidor de desenvolvimento: python run.py"""
import os

from app import create_app

app = create_app()

if __name__ == "__main__":
    # host 0.0.0.0 permite abrir pelo celular na mesma rede (http://IP-do-PC:5000).
    app.run(host=os.getenv("DECOLAE_HOST", "0.0.0.0"), port=int(os.getenv("DECOLAE_PORT", "5000")),
            debug=os.getenv("DECOLAE_DEBUG", "1") == "1")
