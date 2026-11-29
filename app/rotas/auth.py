from flask import Blueprint, abort, current_app, flash, redirect, render_template, request, session, url_for
from werkzeug.security import check_password_hash, generate_password_hash

from .. import repositorio as repo
from ..db import ErroNegocio
from ..util import cpf_valido, somente_digitos, texto

bp = Blueprint("auth", __name__)

INICIO_POR_PERFIL = {
    "Cliente": "cliente.voos",
    "Gerente": "gerente.painel",
    "Administrador": "admin.voos",
}

PREFIXO_POR_PERFIL = {
    "Cliente": "/cliente/",
    "Gerente": "/gerente/",
    "Administrador": "/admin/",
}


def _destino_seguro(proximo, tipo=None):
    if not proximo or not proximo.startswith("/") or proximo.startswith("//"):
        return None
    if tipo and not proximo.startswith(PREFIXO_POR_PERFIL.get(tipo, "")):
        return None
    return proximo


@bp.route("/")
def inicio():
    if session.get("tipo") in INICIO_POR_PERFIL:
        return redirect(url_for(INICIO_POR_PERFIL[session["tipo"]]))
    voos = repo.voos_em_destaque(6)
    return render_template("publico/inicio.html", voos=voos, destinos=repo.destinos_em_oferta(),
                           numeros=repo.numeros_publicos(), proximo=voos[0] if voos else None)


def _iniciar_sessao(usuario):
    session.clear()
    session.update(email=usuario["email"], nome=usuario["nome"], tipo=usuario["tipo_usuario"])


@bp.route("/entrar", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        email = texto("email")
        senha = request.form.get("senha") or ""
        usuario = repo.buscar_usuario(email) if email else None
        if not usuario or not check_password_hash(usuario["senha_hash"], senha):
            flash("E-mail ou senha incorretos.", "erro")
            return render_template("auth/login.html", email=email, demo=_demo_ativo()), 401
        if usuario["tipo_usuario"] == "Cliente":
            cliente = repo.dados_cliente(usuario["email"])
            if not cliente or cliente["status_cliente"] != "Ativo":
                flash("Esta conta não está ativa.", "erro")
                return render_template("auth/login.html", email=email, demo=_demo_ativo()), 403
        _iniciar_sessao(usuario)
        destino = _destino_seguro(request.args.get("proximo"), usuario["tipo_usuario"])
        return redirect(destino or url_for(INICIO_POR_PERFIL[usuario["tipo_usuario"]]))
    return render_template("auth/login.html", email=None, demo=_demo_ativo())


def _demo_ativo():
    return current_app.config.get("DEMO_ATIVO", False)


@bp.route("/entrar/demonstracao", methods=["POST"])
def login_demonstracao():
    if not _demo_ativo():
        abort(404)
    perfil = request.form.get("perfil")
    email = current_app.config["CONTAS_DEMO"].get(perfil)
    usuario = repo.buscar_usuario(email) if email else None
    if not usuario or usuario["tipo_usuario"] != perfil:
        flash("Conta de demonstração não encontrada. Rode python povoar.py.", "erro")
        return redirect(url_for("auth.login"))
    _iniciar_sessao(usuario)
    return redirect(url_for(INICIO_POR_PERFIL[perfil]))


@bp.route("/cadastro", methods=["GET", "POST"])
def cadastro():
    dados = {}
    if request.method == "POST":
        dados = {
            "nome": texto("nome"), "email": texto("email"),
            "cpf": somente_digitos(request.form.get("cpf")),
            "telefone": texto("telefone"),
        }
        senha = request.form.get("senha") or ""
        erros = []
        if not all(dados.values()):
            erros.append("Preencha todos os campos.")
        if len(dados["cpf"]) != 11:
            erros.append("O CPF deve ter 11 dígitos.")
        elif not cpf_valido(dados["cpf"]):
            erros.append("CPF inválido.")
        if len(senha) < 8:
            erros.append("A senha deve ter pelo menos 8 caracteres.")
        if senha != request.form.get("senha2"):
            erros.append("As senhas não conferem.")
        if not erros:
            try:
                repo.cadastrar_cliente(dados["email"], dados["nome"],
                                       generate_password_hash(senha), dados["cpf"], dados["telefone"])
                _iniciar_sessao({"email": dados["email"], "nome": dados["nome"], "tipo_usuario": "Cliente"})
                flash("Conta criada. Boa viagem!", "sucesso")
                return redirect(url_for("cliente.voos"))
            except ErroNegocio as e:
                erros.append(e.mensagem)
        for erro in erros:
            flash(erro, "erro")
    return render_template("auth/cadastro.html", dados=dados)


@bp.route("/sair", methods=["POST"])
def sair():
    session.clear()
    return redirect(url_for("auth.login"))
