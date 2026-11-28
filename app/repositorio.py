"""Repositório: único lugar da aplicação que conhece SQL.

Regra de ouro do projeto: toda ESCRITA passa por uma procedure pública
(chamar(...)). Consultas diretas (consultar(...)) são apenas leituras de que
as procedures não tratam: login, catálogos do gerente/administrador, mapa de
assentos e relatórios.
"""
import json
from collections import OrderedDict
from datetime import timedelta

from .db import Saida, chamar, consultar, consultar_um

# =============================================================== autenticação
def buscar_usuario(email):
    return consultar_um(
        "SELECT email, nome, senha_hash, tipo_usuario FROM USUARIO WHERE email = %s", (email,))


def cadastrar_cliente(email, nome, senha_hash, cpf, telefone):
    chamar("sp_cadastrar_cliente", email, nome, senha_hash, cpf, telefone)


def dados_cliente(email):
    return consultar_um("SELECT * FROM CLIENTE WHERE email_usuario = %s", (email,))


# ================================================================== público
# Leituras da landing page (sem login). Mesmo critério de sp_listar_voos:
# voo programado, partida futura e pelo menos um assento livre.
FILTRO_VENDA = """status_voo = 'Programado'
                  AND data_hora_partida > UTC_TIMESTAMP() - INTERVAL 3 HOUR
                  AND assentos_disponiveis > 0"""


def voos_em_destaque(limite=6):
    return consultar(f"""SELECT * FROM vw_voo_disponibilidade WHERE {FILTRO_VENDA}
                          ORDER BY data_hora_partida LIMIT %s""", (limite,))


def destinos_em_oferta():
    return consultar(f"""SELECT local_chegada AS cidade, MIN(preco_base) AS a_partir_de, COUNT(*) AS voos
                           FROM vw_voo_disponibilidade WHERE {FILTRO_VENDA}
                          GROUP BY local_chegada ORDER BY voos DESC, a_partir_de""")


def numeros_publicos():
    return consultar_um(f"""SELECT COUNT(*) AS voos,
                                   COUNT(DISTINCT local_chegada) AS destinos,
                                   COUNT(DISTINCT local_embarque) AS origens
                              FROM vw_voo_disponibilidade WHERE {FILTRO_VENDA}""")


# ==================================================================== cliente
def listar_voos_disponiveis(ator):
    return chamar("sp_listar_voos", ator).linhas


def voo_detalhado(id_voo):
    return consultar_um("SELECT * FROM vw_voo_disponibilidade WHERE id_voo = %s", (id_voo,))


def assentos_ocupados(id_voo):
    linhas = consultar(
        "SELECT numero_assento FROM vw_passagem WHERE id_voo = %s AND ocupa_assento", (id_voo,))
    return {l["numero_assento"] for l in linhas}


def criar_compra(ator, id_voo, forma_pagamento, itens):
    """itens: lista de dicts com cpf, nome, data_nascimento (AAAA-MM-DD) e numero_assento."""
    r = chamar("sp_criar_compra", ator, id_voo, forma_pagamento,
               json.dumps(itens, ensure_ascii=False), Saida("codigo"))
    return r.saidas["codigo"]


def _voos_por_id(ids):
    if not ids:
        return {}
    marcadores = ", ".join(["%s"] * len(ids))
    linhas = consultar(
        f"SELECT * FROM vw_voo_disponibilidade WHERE id_voo IN ({marcadores})", tuple(ids))
    return {l["id_voo"]: l for l in linhas}


def listar_compras(ator):
    compras = chamar("sp_listar_compras", ator).linhas
    voos = _voos_por_id({c["id_voo"] for c in compras})
    for c in compras:
        c["voo"] = voos.get(c["id_voo"])
    return compras


def detalhar_compra(ator, codigo):
    r = chamar("sp_detalhar_compra", ator, codigo)
    compra = r.conjuntos[0][0]
    bilhetes = r.conjuntos[1] if len(r.conjuntos) > 1 else []
    compra["voo"] = voo_detalhado(compra["id_voo"])
    return compra, bilhetes


def confirmar_compra(ator, codigo):
    chamar("sp_confirmar_compra", ator, codigo)


def cancelar_compra(ator, codigo):
    chamar("sp_cancelar_compra", ator, codigo)


# ==================================================================== gerente
def resumo_gerente():
    return consultar_um("""
        SELECT (SELECT COUNT(*) FROM TRAJETO)     AS trajetos,
               (SELECT COUNT(*) FROM AERONAVE)    AS aeronaves,
               (SELECT COUNT(*) FROM FUNCIONARIO) AS funcionarios,
               (SELECT COUNT(*) FROM TRIPULACAO)  AS tripulacoes""")


def listar_trajetos():
    return consultar("""
        SELECT t.*, COUNT(v.id_voo) AS qtd_voos
          FROM TRAJETO t LEFT JOIN VOO v ON v.codigo_trajeto = t.codigo_trajeto
         GROUP BY t.codigo_trajeto
         ORDER BY t.local_embarque, t.local_chegada, t.horario_partida""")


def obter_trajeto(codigo):
    return consultar_um("SELECT * FROM TRAJETO WHERE codigo_trajeto = %s", (codigo,))


def salvar_trajeto(ator, codigo, origem, destino, partida, chegada):
    """codigo=None cria; devolve o código gravado."""
    r = chamar("sp_salvar_trajeto", ator, Saida("id", codigo), origem, destino, partida, chegada)
    return r.saidas["id"]


def listar_aeronaves():
    return consultar("""
        SELECT a.*, COUNT(v.id_voo) AS qtd_voos
          FROM AERONAVE a LEFT JOIN VOO v ON v.identificacao_aeronave = a.identificacao
         GROUP BY a.identificacao ORDER BY a.identificacao""")


def obter_aeronave(identificacao):
    return consultar_um("SELECT * FROM AERONAVE WHERE identificacao = %s", (identificacao,))


def salvar_aeronave(ator, identificacao, modelo, assentos):
    chamar("sp_salvar_aeronave", ator, identificacao, modelo, assentos)


def listar_funcionarios():
    return consultar("""
        SELECT f.*, COUNT(tf.id_tripulacao) AS qtd_composicoes
          FROM FUNCIONARIO f LEFT JOIN TRIPULACAO_FUNCIONARIO tf ON tf.cpf_funcionario = f.cpf
         GROUP BY f.cpf ORDER BY f.cargo, f.nome""")


def obter_funcionario(cpf):
    return consultar_um("SELECT * FROM FUNCIONARIO WHERE cpf = %s", (cpf,))


def contas_internas_disponiveis(cpf_atual=None):
    """Contas Gerente/Administrador ainda sem funcionário (RN15)."""
    return consultar("""
        SELECT u.email, u.nome, u.tipo_usuario FROM USUARIO u
         WHERE u.tipo_usuario IN ('Gerente', 'Administrador')
           AND NOT EXISTS (SELECT 1 FROM FUNCIONARIO f
                            WHERE f.email_usuario = u.email AND f.cpf <> COALESCE(%s, ''))
         ORDER BY u.nome""", (cpf_atual,))


def salvar_funcionario(ator, cpf, nome, cargo, salario, email):
    chamar("sp_salvar_funcionario", ator, cpf, nome, cargo, salario, email)


def listar_tripulacoes():
    equipes = consultar("""
        SELECT t.id_tripulacao, COUNT(v.id_voo) AS qtd_voos
          FROM TRIPULACAO t LEFT JOIN VOO v ON v.id_tripulacao = t.id_tripulacao
         GROUP BY t.id_tripulacao ORDER BY t.id_tripulacao""")
    membros = consultar("""
        SELECT tf.id_tripulacao, tf.funcao_na_tripulacao, f.cpf, f.nome, f.cargo
          FROM TRIPULACAO_FUNCIONARIO tf JOIN FUNCIONARIO f ON f.cpf = tf.cpf_funcionario
         ORDER BY tf.id_tripulacao,
                  FIELD(tf.funcao_na_tripulacao, 'Piloto', 'Copiloto', 'Comissário'), f.nome""")
    por_equipe = OrderedDict((e["id_tripulacao"], {**e, "membros": []}) for e in equipes)
    for m in membros:
        por_equipe[m["id_tripulacao"]]["membros"].append(m)
    return list(por_equipe.values())


def obter_tripulacao(id_tripulacao):
    for t in listar_tripulacoes():
        if t["id_tripulacao"] == id_tripulacao:
            return t
    return None


def salvar_tripulacao(ator, id_tripulacao, membros):
    """membros: lista de dicts {cpf, funcao}. Devolve o id gravado."""
    r = chamar("sp_salvar_tripulacao", ator, Saida("id", id_tripulacao),
               json.dumps(membros, ensure_ascii=False))
    return r.saidas["id"]


def excluir_recurso(ator, tipo, identificador):
    chamar("sp_excluir_recurso", ator, tipo, str(identificador))


# ============================================================== administrador
SQL_RECEITA = """
    SELECT c.id_voo,
           SUM(CASE WHEN c.status_compra = 'Paga' THEN p.preco ELSE 0 END)        AS receita,
           SUM(CASE WHEN c.status_compra = 'Reembolsada' THEN p.preco ELSE 0 END) AS reembolsado
      FROM COMPRA c JOIN PASSAGEM p ON p.codigo_compra = c.codigo_compra
     GROUP BY c.id_voo"""


def listar_voos_admin(status=None):
    sql = f"""
        SELECT d.*, COALESCE(r.receita, 0) AS receita, COALESCE(r.reembolsado, 0) AS reembolsado
          FROM vw_voo_disponibilidade d LEFT JOIN ({SQL_RECEITA}) r ON r.id_voo = d.id_voo"""
    if status:
        return consultar(sql + " WHERE d.status_voo = %s ORDER BY d.data_hora_partida", (status,))
    return consultar(sql + " ORDER BY d.data_hora_partida")


def contagem_voos_por_status():
    linhas = consultar("SELECT status_voo, COUNT(*) AS qtd FROM VOO GROUP BY status_voo")
    return {l["status_voo"]: l["qtd"] for l in linhas}


def obter_voo(id_voo):
    return consultar_um("SELECT * FROM VOO WHERE id_voo = %s", (id_voo,))


def tripulacoes_completas():
    """Somente equipes com pelo menos 4 integrantes aparecem como opção de voo."""
    return [t for t in listar_tripulacoes() if len(t["membros"]) >= 4]


def salvar_voo(ator, id_voo, trajeto, aeronave, tripulacao, partida, chegada, preco):
    r = chamar("sp_salvar_voo", ator, Saida("id", id_voo), trajeto, aeronave, tripulacao,
               partida, chegada, preco)
    return r.saidas["id"]


def cancelar_voo(ator, id_voo):
    chamar("sp_cancelar_voo", ator, id_voo)


def concluir_voo(ator, id_voo):
    chamar("sp_concluir_voo", ator, id_voo)


def expirar_reservas(ator):
    chamar("sp_expirar_reservas", ator)


def reservas_vencidas_pendentes():
    """Compras ainda gravadas como Pendente mas já vencidas pela view."""
    return consultar_um("""
        SELECT COUNT(*) AS qtd FROM vw_compra
         WHERE status_compra = 'Pendente' AND status_compra_efetivo = 'Cancelada'""")["qtd"]


DESCANSO_MINIMO = timedelta(hours=36)   # RN09
JORNADA_MAXIMA = timedelta(hours=12)


def escalas():
    """Agenda de cada funcionário e suas jornadas (RN08/RN09), só para exibição.

    Quem impede uma escala inválida é _validar_escala no banco; aqui apenas
    agrupamos os voos não cancelados do mesmo jeito para o administrador ver.
    """
    linhas = consultar("""
        SELECT f.cpf, f.nome, f.cargo, tf.funcao_na_tripulacao, tf.id_tripulacao,
               v.id_voo, v.data_hora_partida, v.data_hora_chegada, v.status_voo,
               t.local_embarque, t.local_chegada
          FROM FUNCIONARIO f
          JOIN TRIPULACAO_FUNCIONARIO tf ON tf.cpf_funcionario = f.cpf
          JOIN VOO v     ON v.id_tripulacao = tf.id_tripulacao
          JOIN TRAJETO t ON t.codigo_trajeto = v.codigo_trajeto
         WHERE v.status_voo <> 'Cancelado'
         ORDER BY f.nome, f.cpf, v.data_hora_partida, v.id_voo""")
    pessoas = OrderedDict()
    for l in linhas:
        p = pessoas.setdefault(l["cpf"], {"cpf": l["cpf"], "nome": l["nome"],
                                          "cargo": l["cargo"], "jornadas": []})
        jornadas = p["jornadas"]
        if not jornadas or l["data_hora_partida"] - jornadas[-1]["fim"] >= DESCANSO_MINIMO:
            jornadas.append({"inicio": l["data_hora_partida"], "fim": l["data_hora_chegada"], "voos": []})
        j = jornadas[-1]
        j["fim"] = max(j["fim"], l["data_hora_chegada"])
        j["voos"].append(l)
    for p in pessoas.values():
        for j in p["jornadas"]:
            j["duracao"] = j["fim"] - j["inicio"]
            j["excede"] = j["duracao"] > JORNADA_MAXIMA
    return list(pessoas.values())


def relatorio_receita():
    """RN16: o total preserva o preço original; a receita considera o estado."""
    por_estado = consultar("""
        SELECT c.status_compra, COUNT(DISTINCT c.codigo_compra) AS compras,
               COUNT(p.codigo_bilhete) AS bilhetes, COALESCE(SUM(p.preco), 0) AS valor
          FROM COMPRA c JOIN PASSAGEM p ON p.codigo_compra = c.codigo_compra
         GROUP BY c.status_compra
         ORDER BY FIELD(c.status_compra, 'Paga', 'Pendente', 'Reembolsada', 'Cancelada')""")
    por_trajeto = consultar(f"""
        SELECT t.local_embarque, t.local_chegada, COUNT(DISTINCT v.id_voo) AS voos,
               COALESCE(SUM(r.receita), 0) AS receita
          FROM TRAJETO t JOIN VOO v ON v.codigo_trajeto = t.codigo_trajeto
          LEFT JOIN ({SQL_RECEITA}) r ON r.id_voo = v.id_voo
         GROUP BY t.local_embarque, t.local_chegada
         ORDER BY receita DESC, voos DESC""")
    return por_estado, por_trajeto
