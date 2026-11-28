"""Decolaê — camada de aplicação (Flask)."""
import secrets

from flask import Flask, abort, flash, redirect, render_template, request, session, url_for

from .config import Config
from . import repositorio as repo
from .db import ErroNegocio, fechar_conexao
from .util import registrar_filtros


def create_app(config=None):
    app = Flask(__name__)
    app.config.from_object(Config)
    if config:
        app.config.update(config)

    from .rotas import admin, auth, cliente, gerente
    for modulo in (auth, cliente, gerente, admin):
        app.register_blueprint(modulo.bp)

    app.teardown_appcontext(fechar_conexao)
    registrar_filtros(app)

    # Proteção simples contra CSRF: todo formulário POST leva o token da sessão.
    @app.context_processor
    def token_csrf():
        if "csrf" not in session:
            session["csrf"] = secrets.token_urlsafe(24)
        return {"csrf_token": session["csrf"]}

    @app.before_request
    def verificar_csrf():
        if request.method == "POST" and not app.config.get("TESTING_SEM_CSRF"):
            enviado = request.form.get("csrf")
            if not enviado or enviado != session.get("csrf"):
                abort(400, "Formulário expirado; recarregue a página.")

    # Sessão "órfã": o cookie guarda um e-mail que não existe mais no banco (por exemplo,
    # depois de recriar o banco) ou cujo perfil mudou. Encerra a sessão em vez de dar erro.
    @app.before_request
    def validar_sessao():
        if request.endpoint == "static" or not session.get("email"):
            return None
        usuario = repo.buscar_usuario(session["email"])
        if not usuario or usuario["tipo_usuario"] != session.get("tipo"):
            session.clear()
            flash("Sua sessão expirou. Entre novamente.", "aviso")
            return redirect(url_for("auth.login"))
        return None

    # Rede de segurança: uma recusa do banco não tratada na rota vira página de erro, não 500.
    @app.errorhandler(ErroNegocio)
    def recusa_do_banco(e):
        return render_template("erro.html", titulo="Operação não permitida", mensagem=e.mensagem), 409

    @app.errorhandler(400)
    def requisicao_invalida(e):
        return render_template("erro.html", titulo="Requisição inválida",
                               mensagem=getattr(e, "description", "")), 400

    @app.errorhandler(403)
    def proibido(_e):
        return render_template("erro.html", titulo="Acesso negado",
                               mensagem="Seu perfil não tem permissão para esta página."), 403

    @app.errorhandler(404)
    def nao_encontrado(_e):
        return render_template("erro.html", titulo="Não encontrado",
                               mensagem="O registro ou a página procurada não existe."), 404

    return app
