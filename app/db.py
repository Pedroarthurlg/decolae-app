"""Acesso ao MySQL.

- Uma conexão por requisição (guardada em flask.g) e fechada ao final.
- autocommit ligado: as procedures de escrita abrem e fecham a própria transação
  (o 03_procedures.sql exige que sejam chamadas fora de uma transação da aplicação).
- Parâmetros OUT/INOUT são passados por variáveis de sessão (@_nome), lidas logo
  depois do CALL na mesma conexão.
- Erros do MySQL viram ErroNegocio com mensagem legível para a tela.
"""
import re
from dataclasses import dataclass, field

import pymysql
from flask import current_app, g

# Somente as 16 rotinas públicas podem ser chamadas pela aplicação.
PROCEDURES_PUBLICAS = {
    "sp_cadastrar_cliente", "sp_salvar_funcionario", "sp_salvar_trajeto",
    "sp_salvar_aeronave", "sp_salvar_tripulacao", "sp_salvar_voo",
    "sp_cancelar_voo", "sp_concluir_voo", "sp_excluir_recurso",
    "sp_criar_compra", "sp_confirmar_compra", "sp_cancelar_compra",
    "sp_expirar_reservas", "sp_listar_voos", "sp_listar_compras",
    "sp_detalhar_compra",
}

# Mesmas configurações de sessão usadas nos scripts SQL do projeto.
INIT_SESSAO = (
    "SET NAMES utf8mb4 COLLATE utf8mb4_0900_as_cs, "
    "time_zone = '-03:00', "
    "sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,"
    "ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION'"
)


class ErroNegocio(Exception):
    """Erro que pode ser mostrado ao usuário."""

    def __init__(self, mensagem, codigo=None):
        super().__init__(mensagem)
        self.mensagem = mensagem
        self.codigo = codigo


@dataclass
class Saida:
    """Marca um parâmetro OUT (valor=None) ou INOUT (valor informado)."""
    nome: str
    valor: object = None


@dataclass
class Resultado:
    conjuntos: list = field(default_factory=list)   # um item por SELECT devolvido
    saidas: dict = field(default_factory=dict)      # valores OUT/INOUT

    @property
    def linhas(self):
        return self.conjuntos[0] if self.conjuntos else []


def nova_conexao(cfg=None, **sobrescrever):
    cfg = cfg or current_app.config
    params = dict(
        host=cfg["DB_HOST"], port=cfg["DB_PORT"], user=cfg["DB_USER"],
        password=cfg["DB_PASSWORD"], database=cfg["DB_NAME"],
        charset="utf8mb4", autocommit=True, init_command=INIT_SESSAO,
        cursorclass=pymysql.cursors.DictCursor,
    )
    params.update(sobrescrever)
    return pymysql.connect(**params)


def conexao():
    if "db" not in g:
        g.db = nova_conexao()
    return g.db


def fechar_conexao(_exc=None):
    db = g.pop("db", None)
    if db is not None:
        db.close()


# ---------------------------------------------------------------- consultas
def consultar(sql, args=None, con=None):
    try:
        with (con or conexao()).cursor() as cur:
            cur.execute(sql, args)
            return cur.fetchall()
    except pymysql.MySQLError as e:
        raise traduzir_erro(e) from e


def consultar_um(sql, args=None, con=None):
    linhas = consultar(sql, args, con)
    return linhas[0] if linhas else None


def chamar(procedure, *params, con=None):
    """Executa CALL procedure(...). Use Saida('nome', valor) para OUT/INOUT."""
    if procedure not in PROCEDURES_PUBLICAS:
        raise ValueError(f"Procedure não permitida: {procedure}")
    con = con or conexao()
    marcadores, valores, saidas = [], [], []
    try:
        with con.cursor() as cur:
            for p in params:
                if isinstance(p, Saida):
                    var = f"@_{p.nome}"
                    cur.execute(f"SET {var} = %s", (p.valor,))
                    marcadores.append(var)
                    saidas.append((p.nome, var))
                else:
                    marcadores.append("%s")
                    valores.append(p)
            cur.execute(f"CALL {procedure}({', '.join(marcadores)})", valores)
            resultado = Resultado()
            # Uma procedure pode devolver vários SELECTs (ex.: sp_detalhar_compra);
            # todos precisam ser consumidos antes do próximo comando na conexão.
            while True:
                if cur.description:
                    resultado.conjuntos.append(list(cur.fetchall()))
                if not cur.nextset():
                    break
            if saidas:
                cur.execute("SELECT " + ", ".join(f"{v} AS `{n}`" for n, v in saidas))
                resultado.saidas = cur.fetchone()
            return resultado
    except pymysql.MySQLError as e:
        raise traduzir_erro(e) from e


# ---------------------------------------------------------- tradução de erros
MENSAGENS_CHECK = {
    "ck_usuario_1": "Tipo de usuário inválido.",
    "ck_usuario_2": "Informe o nome.",
    "ck_usuario_3": "Hash de senha inválido.",
    "ck_usuario_4": "E-mail em formato inválido.",
    "ck_usuario_5": "O e-mail não pode ter espaços no início ou no fim.",
    "ck_passageiro_1": "CPF do passageiro deve ter 11 dígitos.",
    "ck_passageiro_2": "Informe o nome do passageiro.",
    "ck_trajeto_1": "Informe o local de embarque.",
    "ck_trajeto_2": "Informe o local de chegada.",
    "ck_aeronave_1": "O número de assentos deve ser maior que zero.",
    "ck_aeronave_2": "Informe a identificação da aeronave.",
    "ck_aeronave_3": "Informe o modelo da aeronave.",
    "ck_cliente_1": "CPF deve ter 11 dígitos.",
    "ck_cliente_3": "Informe o telefone.",
    "ck_funcionario_1": "CPF do funcionário deve ter 11 dígitos.",
    "ck_funcionario_2": "O salário não pode ser negativo.",
    "ck_funcionario_3": "Informe o nome do funcionário.",
    "ck_funcionario_4": "Informe o cargo do funcionário.",
    "ck_voo_1": "A chegada deve ser posterior à partida.",
    "ck_voo_2": "O preço não pode ser negativo.",
    "ck_compra_2": "Forma de pagamento inválida.",
    "ck_passagem_1": "Número de assento inválido.",
}

MENSAGENS_DUPLICIDADE = {
    "USUARIO.PRIMARY": "Já existe uma conta com este e-mail.",
    "CLIENTE.PRIMARY": "Já existe um cliente com este CPF.",
    "AERONAVE.PRIMARY": "Já existe uma aeronave com esta identificação.",
    "FUNCIONARIO.uq_funcionario_email_usuario": "Esta conta já está vinculada a outro funcionário.",
    "TRIPULACAO_FUNCIONARIO.PRIMARY": "O mesmo funcionário foi incluído duas vezes na tripulação.",
    "PASSAGEM.uq_passagem_compra_assento": "O mesmo assento foi escolhido duas vezes na compra.",
}


def traduzir_erro(e):
    codigo = e.args[0] if e.args else None
    texto = e.args[1] if len(e.args) > 1 else str(e)
    if codigo == 1644:                       # SIGNAL SQLSTATE '45000' das procedures
        return ErroNegocio(texto, codigo)
    if codigo == 3819:                       # CHECK violado
        m = re.search(r"'([^']+)'", texto)
        return ErroNegocio(MENSAGENS_CHECK.get(m.group(1) if m else "", "Valor inválido."), codigo)
    if codigo == 1062:                       # UNIQUE / PK repetida
        # No Windows (lower_case_table_names=1) o MySQL informa 'usuario.PRIMARY'.
        m = re.search(r"for key '([^']+)'", texto)
        chave = m.group(1).lower() if m else ""
        mensagens = {k.lower(): v for k, v in MENSAGENS_DUPLICIDADE.items()}
        return ErroNegocio(mensagens.get(chave, "Registro repetido."), codigo)
    if codigo == 1452:
        return ErroNegocio("Referência inexistente: confira trajeto, aeronave, tripulação ou funcionário.", codigo)
    if codigo == 1451:
        return ErroNegocio("Registro utilizado em voos ou composições: não pode ser excluído.", codigo)
    if codigo == 1406:
        return ErroNegocio("Algum campo excede o tamanho permitido.", codigo)
    if codigo in (1292, 1366, 1265):
        return ErroNegocio("Algum campo está em formato inválido.", codigo)
    if codigo in (1205, 1213):
        return ErroNegocio("O sistema está ocupado com outra operação; tente novamente.", codigo)
    return ErroNegocio(f"Erro no banco de dados ({codigo}).", codigo)
