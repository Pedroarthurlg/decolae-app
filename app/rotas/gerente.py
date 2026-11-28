"""Área do gerente: trajetos, aeronaves, funcionários e tripulações."""
from flask import Blueprint, abort, flash, redirect, render_template, request, url_for

from .. import repositorio as repo
from ..db import ErroNegocio
from ..util import ator, decimal_br, exige_perfil, somente_digitos, texto

bp = Blueprint("gerente", __name__, url_prefix="/gerente")

CARGOS = ["Piloto", "Copiloto", "Comissário"]

# tipo usado na URL -> (literal de sp_excluir_recurso, rota da listagem, nome exibido)
RECURSOS = {
    "trajetos": ("Trajeto", "gerente.trajetos", "Trajeto"),
    "aeronaves": ("Aeronave", "gerente.aeronaves", "Aeronave"),
    "funcionarios": ("Funcionario", "gerente.funcionarios", "Funcionário"),
    "tripulacoes": ("Tripulacao", "gerente.tripulacoes", "Tripulação"),
}


@bp.route("/")
@exige_perfil("Gerente")
def painel():
    return render_template("gerente/painel.html", resumo=repo.resumo_gerente(),
                           trajetos=repo.listar_trajetos()[:6])


@bp.route("/<tipo>/<path:identificador>/excluir", methods=["POST"])
@exige_perfil("Gerente")
def excluir(tipo, identificador):
    if tipo not in RECURSOS:
        abort(404)
    literal, rota, nome = RECURSOS[tipo]
    try:
        repo.excluir_recurso(ator(), literal, identificador)
        flash(f"{nome} excluído(a).", "sucesso")
    except ErroNegocio as e:
        flash(e.mensagem, "erro")
    return redirect(url_for(rota))


# ------------------------------------------------------------------ trajetos
@bp.route("/trajetos")
@exige_perfil("Gerente")
def trajetos():
    return render_template("gerente/trajetos.html", trajetos=repo.listar_trajetos())


@bp.route("/trajetos/novo", methods=["GET", "POST"])
@bp.route("/trajetos/<int:codigo>/editar", methods=["GET", "POST"])
@exige_perfil("Gerente")
def trajeto_form(codigo=None):
    atual = repo.obter_trajeto(codigo) if codigo else None
    if codigo and not atual:
        abort(404)
    base = atual or (repo.obter_trajeto(request.args.get("duplicar", type=int))
                     if request.args.get("duplicar") else None)
    dados = {"local_embarque": base["local_embarque"], "local_chegada": base["local_chegada"],
             "horario_partida": base["horario_partida"], "horario_chegada": base["horario_chegada"]} if base else {}
    if request.method == "POST":
        dados = {"local_embarque": texto("origem"), "local_chegada": texto("destino"),
                 "horario_partida": texto("partida"), "horario_chegada": texto("chegada")}
        if not all(dados.values()):
            flash("Preencha origem, destino e horários.", "erro")
        else:
            try:
                novo = repo.salvar_trajeto(ator(), codigo, dados["local_embarque"], dados["local_chegada"],
                                           dados["horario_partida"], dados["horario_chegada"])
                flash(f"Trajeto #{novo} salvo.", "sucesso")
                return redirect(url_for("gerente.trajetos"))
            except ErroNegocio as e:
                flash(e.mensagem, "erro")
    em_uso = bool(codigo) and any(t["codigo_trajeto"] == codigo and t["qtd_voos"]
                                  for t in repo.listar_trajetos())
    return render_template("gerente/trajeto_form.html", codigo=codigo, dados=dados, em_uso=em_uso)


# ----------------------------------------------------------------- aeronaves
@bp.route("/aeronaves")
@exige_perfil("Gerente")
def aeronaves():
    return render_template("gerente/aeronaves.html", aeronaves=repo.listar_aeronaves())


@bp.route("/aeronaves/nova", methods=["GET", "POST"])
@bp.route("/aeronaves/<identificacao>/editar", methods=["GET", "POST"])
@exige_perfil("Gerente")
def aeronave_form(identificacao=None):
    atual = repo.obter_aeronave(identificacao) if identificacao else None
    if identificacao and not atual:
        abort(404)
    dados = dict(atual) if atual else {}
    if request.method == "POST":
        dados = {"identificacao": identificacao or (texto("identificacao") or "").upper(),
                 "modelo": texto("modelo"), "numero_assentos": request.form.get("assentos", type=int)}
        if not dados["identificacao"] or not dados["modelo"] or not dados["numero_assentos"]:
            flash("Preencha identificação, modelo e número de assentos.", "erro")
        elif not identificacao and repo.obter_aeronave(dados["identificacao"]):
            flash("Já existe uma aeronave com esta identificação.", "erro")
        else:
            try:
                repo.salvar_aeronave(ator(), dados["identificacao"], dados["modelo"], dados["numero_assentos"])
                flash(f"Aeronave {dados['identificacao']} salva.", "sucesso")
                return redirect(url_for("gerente.aeronaves"))
            except ErroNegocio as e:
                flash(e.mensagem, "erro")
    em_uso = bool(identificacao) and any(a["identificacao"] == identificacao and a["qtd_voos"]
                                         for a in repo.listar_aeronaves())
    return render_template("gerente/aeronave_form.html", identificacao=identificacao,
                           dados=dados, em_uso=em_uso)


# -------------------------------------------------------------- funcionários
@bp.route("/funcionarios")
@exige_perfil("Gerente")
def funcionarios():
    return render_template("gerente/funcionarios.html", funcionarios=repo.listar_funcionarios())


@bp.route("/funcionarios/novo", methods=["GET", "POST"])
@bp.route("/funcionarios/<cpf>/editar", methods=["GET", "POST"])
@exige_perfil("Gerente")
def funcionario_form(cpf=None):
    atual = repo.obter_funcionario(cpf) if cpf else None
    if cpf and not atual:
        abort(404)
    dados = dict(atual) if atual else {}
    if request.method == "POST":
        dados = {"cpf": cpf or somente_digitos(request.form.get("cpf")), "nome": texto("nome"),
                 "cargo": texto("cargo"), "salario": decimal_br(request.form.get("salario")),
                 "email_usuario": texto("email")}
        if len(dados["cpf"]) != 11:
            flash("O CPF deve ter 11 dígitos.", "erro")
        elif not dados["nome"] or dados["cargo"] not in CARGOS or dados["salario"] is None:
            flash("Preencha nome, cargo e salário válidos.", "erro")
        elif not cpf and repo.obter_funcionario(dados["cpf"]):
            flash("Já existe um funcionário com este CPF.", "erro")
        else:
            try:
                repo.salvar_funcionario(ator(), dados["cpf"], dados["nome"], dados["cargo"],
                                        dados["salario"], dados["email_usuario"])
                flash(f"Funcionário {dados['nome']} salvo.", "sucesso")
                return redirect(url_for("gerente.funcionarios"))
            except ErroNegocio as e:
                flash(e.mensagem, "erro")
    return render_template("gerente/funcionario_form.html", cpf=cpf, dados=dados, cargos=CARGOS,
                           contas=repo.contas_internas_disponiveis(cpf))


# --------------------------------------------------------------- tripulações
@bp.route("/tripulacoes")
@exige_perfil("Gerente")
def tripulacoes():
    return render_template("gerente/tripulacoes.html", tripulacoes=repo.listar_tripulacoes())


@bp.route("/tripulacoes/nova", methods=["GET", "POST"])
@bp.route("/tripulacoes/<int:id_tripulacao>/editar", methods=["GET", "POST"])
@exige_perfil("Gerente")
def tripulacao_form(id_tripulacao=None):
    atual = repo.obter_tripulacao(id_tripulacao) if id_tripulacao else None
    if id_tripulacao and not atual:
        abort(404)
    base = atual or (repo.obter_tripulacao(request.args.get("duplicar", type=int))
                     if request.args.get("duplicar") else None)
    # A função vem da vaga escolhida no formulário (piloto, copiloto ou comissário),
    # e cada vaga só oferece cargos compatíveis (RN06); o banco confere de novo.
    escolha = {"piloto": None, "copiloto": None, "comissarios": []}
    for m in (base["membros"] if base else []):
        if m["funcao_na_tripulacao"] == "Piloto":
            escolha["piloto"] = m["cpf"]
        elif m["funcao_na_tripulacao"] == "Copiloto":
            escolha["copiloto"] = m["cpf"]
        else:
            escolha["comissarios"].append(m["cpf"])
    if request.method == "POST":
        escolha = {"piloto": request.form.get("piloto") or None,
                   "copiloto": request.form.get("copiloto") or None,
                   "comissarios": list(dict.fromkeys(request.form.getlist("comissarios")))}
        erro = _validar_equipe(escolha)
        if erro:
            flash(erro, "erro")
        else:
            membros = ([{"cpf": escolha["piloto"], "funcao": "Piloto"},
                        {"cpf": escolha["copiloto"], "funcao": "Copiloto"}]
                       + [{"cpf": c, "funcao": "Comissário"} for c in escolha["comissarios"]])
            try:
                novo = repo.salvar_tripulacao(ator(), id_tripulacao, membros)
                flash(f"Tripulação #{novo} salva.", "sucesso")
                return redirect(url_for("gerente.tripulacoes"))
            except ErroNegocio as e:
                flash(e.mensagem, "erro")
    funcionarios = repo.listar_funcionarios()
    por_cargo = {c: [f for f in funcionarios if f["cargo"] == c] for c in CARGOS}
    return render_template("gerente/tripulacao_form.html", id_tripulacao=id_tripulacao,
                           em_uso=bool(atual and atual["qtd_voos"]), escolha=escolha, por_cargo=por_cargo)


def _validar_equipe(escolha):
    """Mensagens amigáveis antes do banco; _validar_composicao continua sendo a regra (RN05/RN06)."""
    if not escolha["piloto"] or not escolha["copiloto"]:
        return "Escolha o piloto e o copiloto."
    if escolha["piloto"] == escolha["copiloto"]:
        return "O piloto e o copiloto devem ser pessoas diferentes."
    if len(escolha["comissarios"]) < 2:
        return "Selecione pelo menos dois comissários."
    return None
