"""Área do administrador: voos, escalas e relatórios."""
from flask import Blueprint, abort, flash, redirect, render_template, request, url_for

from .. import repositorio as repo
from ..db import ErroNegocio
from ..util import agora, ator, datetime_local, decimal_br, exige_perfil

bp = Blueprint("admin", __name__, url_prefix="/admin")

ABAS = ["Programado", "Concluído", "Cancelado"]


@bp.route("/voos")
@exige_perfil("Administrador")
def voos():
    status = request.args.get("status", "Programado")
    if status not in ABAS:
        status = "Programado"
    return render_template("admin/voos.html", voos=repo.listar_voos_admin(status), status=status,
                           abas=ABAS, contagem=repo.contagem_voos_por_status(),
                           vencidas=repo.reservas_vencidas_pendentes(), agora=agora())


@bp.route("/voos/novo", methods=["GET", "POST"])
@bp.route("/voos/<int:id_voo>/editar", methods=["GET", "POST"])
@exige_perfil("Administrador")
def voo_form(id_voo=None):
    atual = repo.obter_voo(id_voo) if id_voo else None
    if id_voo and not atual:
        abort(404)
    dados = dict(atual) if atual else {}
    if request.method == "POST":
        dados = {
            "codigo_trajeto": request.form.get("trajeto", type=int),
            "identificacao_aeronave": request.form.get("aeronave"),
            "id_tripulacao": request.form.get("tripulacao", type=int),
            "data_hora_partida": datetime_local(request.form.get("partida")),
            "data_hora_chegada": datetime_local(request.form.get("chegada")),
            "preco_base": decimal_br(request.form.get("preco")),
        }
        if any(v is None for v in dados.values()):
            flash("Preencha trajeto, aeronave, tripulação, horários e preço.", "erro")
        else:
            try:
                # sp_salvar_voo revalida escala (RN03, RN05–RN09) e ocupação (RN11, RN23).
                novo = repo.salvar_voo(ator(), id_voo, dados["codigo_trajeto"],
                                       dados["identificacao_aeronave"], dados["id_tripulacao"],
                                       dados["data_hora_partida"], dados["data_hora_chegada"],
                                       dados["preco_base"])
                flash(f"Voo #{novo} salvo e escala validada.", "sucesso")
                return redirect(url_for("admin.voos"))
            except ErroNegocio as e:
                flash(e.mensagem, "erro")
    return render_template("admin/voo_form.html", id_voo=id_voo, dados=dados,
                           trajetos=repo.listar_trajetos(), aeronaves=repo.listar_aeronaves(),
                           tripulacoes=repo.tripulacoes_completas())


@bp.route("/voos/<int:id_voo>/cancelar", methods=["POST"])
@exige_perfil("Administrador")
def cancelar(id_voo):
    try:
        repo.cancelar_voo(ator(), id_voo)
        flash(f"Voo #{id_voo} cancelado; compras pendentes canceladas e pagas reembolsadas.", "sucesso")
    except ErroNegocio as e:
        flash(e.mensagem, "erro")
    return redirect(url_for("admin.voos"))


@bp.route("/voos/<int:id_voo>/concluir", methods=["POST"])
@exige_perfil("Administrador")
def concluir(id_voo):
    try:
        repo.concluir_voo(ator(), id_voo)
        flash(f"Voo #{id_voo} concluído.", "sucesso")
    except ErroNegocio as e:
        flash(e.mensagem, "erro")
    return redirect(url_for("admin.voos", status="Concluído"))


@bp.route("/reservas/expirar", methods=["POST"])
@exige_perfil("Administrador")
def expirar():
    try:
        repo.expirar_reservas(ator())
        flash("Reservas vencidas atualizadas para Cancelada.", "sucesso")
    except ErroNegocio as e:
        flash(e.mensagem, "erro")
    return redirect(url_for("admin.voos"))


@bp.route("/escalas")
@exige_perfil("Administrador")
def escalas():
    return render_template("admin/escalas.html", pessoas=repo.escalas())


@bp.route("/relatorios")
@exige_perfil("Administrador")
def relatorios():
    por_estado, por_trajeto = repo.relatorio_receita()
    return render_template("admin/relatorios.html", por_estado=por_estado, por_trajeto=por_trajeto)
