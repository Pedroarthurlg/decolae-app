"""Área do cliente: busca de voos, reserva com mapa de assentos e compras."""
import unicodedata
from datetime import datetime

from flask import Blueprint, abort, flash, redirect, render_template, request, url_for

from .. import repositorio as repo
from ..db import ErroNegocio
from ..util import agora, ator, exige_perfil, somente_digitos

bp = Blueprint("cliente", __name__, url_prefix="/cliente")

FORMAS_PAGAMENTO = ["Pix", "Cartão", "Boleto"]


def _normalizar(texto):
    """Compara 'São Paulo' com 'sao paulo' (sem acento e sem caixa)."""
    texto = unicodedata.normalize("NFD", texto or "")
    return "".join(c for c in texto if unicodedata.category(c) != "Mn").casefold().strip()


@bp.route("/voos")
@exige_perfil("Cliente")
def voos():
    filtros = {k: (request.args.get(k) or "").strip() for k in ("origem", "destino", "data")}
    lista = repo.listar_voos_disponiveis(ator())
    # sp_listar_voos não recebe filtros: aplicamos sobre o resultado da procedure.
    if filtros["origem"]:
        lista = [v for v in lista if _normalizar(filtros["origem"]) in _normalizar(v["local_embarque"])]
    if filtros["destino"]:
        lista = [v for v in lista if _normalizar(filtros["destino"]) in _normalizar(v["local_chegada"])]
    if filtros["data"]:
        lista = [v for v in lista if v["data_voo"].isoformat() == filtros["data"]]
    return render_template("cliente/voos.html", voos=lista, filtros=filtros)


@bp.route("/voos/<int:id_voo>", methods=["GET", "POST"])
@exige_perfil("Cliente")
def reservar(id_voo):
    voo = repo.voo_detalhado(id_voo)
    if not voo:
        abort(404)
    passageiros = []
    if request.method == "POST":
        assentos = sorted({int(a) for a in request.form.getlist("assento") if a.isdigit()})
        for n in assentos:
            passageiros.append({
                "numero_assento": n,
                "cpf": somente_digitos(request.form.get(f"cpf_{n}")),
                "nome": (request.form.get(f"nome_{n}") or "").strip(),
                "data_nascimento": request.form.get(f"nascimento_{n}") or "",
            })
        forma = request.form.get("forma")
        erro = _validar_reserva(passageiros, forma)
        if erro:
            flash(erro, "erro")
        else:
            try:
                codigo = repo.criar_compra(ator(), id_voo, forma, passageiros)
                flash("Reserva criada. Confirme o pagamento em até 15 minutos.", "sucesso")
                return redirect(url_for("cliente.compra", codigo=codigo))
            except ErroNegocio as e:
                flash(e.mensagem, "erro")
                voo = repo.voo_detalhado(id_voo)   # ocupação pode ter mudado
    ocupados = repo.assentos_ocupados(id_voo)
    disponivel = voo["status_voo"] == "Programado" and voo["data_hora_partida"] > agora()
    return render_template("cliente/reservar.html", voo=voo, ocupados=ocupados,
                           disponivel=disponivel, passageiros=passageiros,
                           formas=FORMAS_PAGAMENTO, cliente=repo.dados_cliente(ator()))


def _validar_reserva(passageiros, forma):
    """Checagem amigável antes de chamar o banco; a palavra final é de sp_criar_compra."""
    if not passageiros:
        return "Escolha pelo menos um assento."
    if forma not in FORMAS_PAGAMENTO:
        return "Escolha a forma de pagamento."
    for p in passageiros:
        rotulo = f"Assento {p['numero_assento']}"
        if len(p["cpf"]) != 11:
            return f"{rotulo}: CPF deve ter 11 dígitos."
        if not p["nome"]:
            return f"{rotulo}: informe o nome do passageiro."
        try:
            if datetime.strptime(p["data_nascimento"], "%Y-%m-%d").date() > agora().date():
                return f"{rotulo}: data de nascimento no futuro."
        except ValueError:
            return f"{rotulo}: informe a data de nascimento."
    return None


@bp.route("/compras")
@exige_perfil("Cliente")
def compras():
    return render_template("cliente/compras.html", compras=repo.listar_compras(ator()))


@bp.route("/compras/<int:codigo>")
@exige_perfil("Cliente")
def compra(codigo):
    try:
        dados, bilhetes = repo.detalhar_compra(ator(), codigo)
    except ErroNegocio as e:            # inexistente ou de outro cliente (RN25)
        flash(e.mensagem, "erro")
        return redirect(url_for("cliente.compras"))
    voo = dados["voo"]
    pode_cancelar = (dados["status_compra_efetivo"] in ("Pendente", "Paga")
                     and voo["data_hora_partida"] > agora())
    return render_template("cliente/compra.html", compra=dados, bilhetes=bilhetes,
                           voo=voo, pode_cancelar=pode_cancelar, agora=agora())


@bp.route("/compras/<int:codigo>/confirmar", methods=["POST"])
@exige_perfil("Cliente")
def confirmar(codigo):
    try:
        repo.confirmar_compra(ator(), codigo)
        flash("Pagamento confirmado. Passagens emitidas!", "sucesso")
    except ErroNegocio as e:
        flash(e.mensagem, "erro")
    return redirect(url_for("cliente.compra", codigo=codigo))


@bp.route("/compras/<int:codigo>/cancelar", methods=["POST"])
@exige_perfil("Cliente")
def cancelar(codigo):
    try:
        repo.cancelar_compra(ator(), codigo)
        flash("Compra cancelada. Se estava paga, o reembolso integral foi registrado.", "sucesso")
    except ErroNegocio as e:
        flash(e.mensagem, "erro")
    return redirect(url_for("cliente.compra", codigo=codigo))
