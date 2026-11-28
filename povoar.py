"""Povoamento inicial do Decolaê (preparação do sistema + dados de demonstração).

Uso:  python povoar.py
Requer o banco recém-criado pelos scripts sql/01..04. Usa a conta administrativa
(DECOLAE_ADMIN_USER / DECOLAE_ADMIN_PASSWORD, padrão root sem senha) porque:
  * contas internas (Gerente/Administrador) não têm procedure de cadastro: a RN24
    diz que são criadas na preparação inicial do sistema;
  * o voo histórico "Concluído" está no passado e sp_salvar_voo só aceita partida futura.
Todo o restante é gravado pelas PROCEDURES, com os mesmos atores que a aplicação usa.

As datas dos voos são relativas ao dia da execução, para a demonstração sempre ter
voos futuros. Senha de todas as contas de demonstração: decolae123
"""
import json
import os
import sys
from datetime import date, datetime, time, timedelta

from werkzeug.security import generate_password_hash

from app.config import Config
from app.db import Saida, chamar, nova_conexao
from app.util import agora

SENHA = "decolae123"
GERENTE = "gerente@decolae.com.br"
ADMIN = "admin@decolae.com.br"
MARIA = "maria@exemplo.com"
JOAO = "joao@exemplo.com"


def cpf(base9):
    """Completa 9 dígitos com os dígitos verificadores, gerando um CPF válido."""
    d = [int(c) for c in base9]
    for _ in range(2):
        soma = sum(v * p for v, p in zip(d, range(len(d) + 1, 1, -1)))
        d.append(0 if soma % 11 < 2 else 11 - soma % 11)
    return "".join(map(str, d))


def em(dias, hhmm):
    h, m = map(int, hhmm.split(":"))
    return datetime.combine(agora().date() + timedelta(days=dias), time(h, m))


def main():
    con = nova_conexao({k: getattr(Config, k) for k in ("DB_HOST", "DB_PORT", "DB_USER", "DB_PASSWORD", "DB_NAME")},
                       user=os.getenv("DECOLAE_ADMIN_USER", "root"),
                       password=os.getenv("DECOLAE_ADMIN_PASSWORD", ""))
    cur = con.cursor()
    cur.execute("SELECT COUNT(*) AS n FROM USUARIO")
    if cur.fetchone()["n"]:
        sys.exit("O banco já tem usuários. Recrie o banco (sql/01..04) antes de povoar.")

    def proc(nome, *args):
        return chamar(nome, *args, con=con)

    # ------------------------------------------------ preparação: contas internas
    for email, nome, tipo in [(GERENTE, "Helena Duarte", "Gerente"),
                              (ADMIN, "Rafael Moreira", "Administrador")]:
        cur.execute("INSERT INTO USUARIO VALUES (%s, %s, %s, %s)",
                    (email, nome, generate_password_hash(SENHA), tipo))
    print("Contas internas criadas.")

    # ------------------------------------------------------------- clientes
    proc("sp_cadastrar_cliente", MARIA, "Maria Souza", generate_password_hash(SENHA), cpf("529982247"), "(32) 99811-2040")
    proc("sp_cadastrar_cliente", JOAO, "João Pereira", generate_password_hash(SENHA), cpf("153509460"), "(31) 98777-1203")

    # --------------------------------------------------------- gerente: cadastros
    trajetos = {}
    for chave, origem, destino, hp, hc in [
        ("bh-sp", "Belo Horizonte", "São Paulo", "07:00", "08:20"),
        ("sp-bh", "São Paulo", "Belo Horizonte", "10:00", "11:20"),
        ("bh-rj", "Belo Horizonte", "Rio de Janeiro", "08:30", "09:30"),
        ("rj-ssa", "Rio de Janeiro", "Salvador", "13:00", "15:10"),
        ("bsb-rec", "Brasília", "Recife", "22:30", "01:15"),
        ("sp-poa", "São Paulo", "Porto Alegre", "16:00", "17:40"),
        ("cwb-bsb", "Curitiba", "Brasília", "06:40", "08:30"),
        ("bh-sjdr", "Belo Horizonte", "São João del-Rei", "09:00", "09:50"),
    ]:
        trajetos[chave] = proc("sp_salvar_trajeto", GERENTE, Saida("id"), origem, destino, hp, hc).saidas["id"]

    for ident, modelo, assentos in [("PR-DCA", "Embraer E175", 76), ("PR-DCB", "ATR 72-600", 68),
                                    ("PR-DCD", "ATR 42-600", 48), ("PT-DCC", "Cessna 208B Grand Caravan", 9)]:
        proc("sp_salvar_aeronave", GERENTE, ident, modelo, assentos)

    f = {}
    for chave, base, nome, cargo, salario in [
        ("p1", "111444777", "Carlos Almeida", "Piloto", 28500), ("p2", "222555888", "Beatriz Lima", "Piloto", 29200),
        ("p3", "333666999", "Eduardo Rocha", "Piloto", 27800), ("c1", "444777000", "Fernanda Costa", "Copiloto", 17400),
        ("c2", "555888111", "Gustavo Nunes", "Copiloto", 16900),
        ("m1", "666999222", "Ana Ribeiro", "Comissário", 6200), ("m2", "777000333", "Bruno Teixeira", "Comissário", 6100),
        ("m3", "888111444", "Camila Freitas", "Comissário", 6300), ("m4", "999222555", "Diego Martins", "Comissário", 6050),
        ("m5", "123456789", "Elisa Barbosa", "Comissário", 6400), ("m6", "987654321", "Felipe Araújo", "Comissário", 6150),
        ("m7", "135792468", "Gabriela Santos", "Comissário", 6000),
    ]:
        f[chave] = cpf(base)
        proc("sp_salvar_funcionario", GERENTE, f[chave], nome, cargo, salario, None)

    def equipe(*membros):
        lista = [{"cpf": f[c], "funcao": fn} for c, fn in membros]
        return proc("sp_salvar_tripulacao", GERENTE, Saida("id"), json.dumps(lista, ensure_ascii=False)).saidas["id"]

    t1 = equipe(("p1", "Piloto"), ("c1", "Copiloto"), ("m1", "Comissário"), ("m2", "Comissário"))
    t2 = equipe(("p2", "Piloto"), ("c2", "Copiloto"), ("m3", "Comissário"), ("m4", "Comissário"))
    # Carlos (p1) também integra a equipe 3, como copiloto: mostra a agenda por pessoa (RN07/RN08).
    t3 = equipe(("p3", "Piloto"), ("p1", "Copiloto"), ("m5", "Comissário"), ("m6", "Comissário"), ("m7", "Comissário"))
    print("Trajetos, aeronaves, funcionários e tripulações cadastrados.")

    # -------------------------------------------------------- administrador: voos
    def voo(trajeto, aeronave, equipe_id, partida, chegada, preco):
        return proc("sp_salvar_voo", ADMIN, Saida("id"), trajetos[trajeto], aeronave, equipe_id,
                    partida, chegada, preco).saidas["id"]

    v1 = voo("bh-sp", "PR-DCA", t1, em(1, "07:00"), em(1, "08:20"), 489.90)
    voo("sp-bh", "PR-DCA", t1, em(1, "10:00"), em(1, "11:20"), 459.90)       # mesma jornada de v1
    v3 = voo("bh-rj", "PR-DCB", t2, em(2, "08:30"), em(2, "09:30"), 329.90)
    voo("rj-ssa", "PR-DCB", t2, em(2, "13:00"), em(2, "15:10"), 612.00)
    v8 = voo("sp-poa", "PR-DCD", t3, em(3, "16:00"), em(3, "17:40"), 398.00)  # será cancelado
    v5 = voo("bsb-rec", "PR-DCA", t3, em(3, "22:30"), em(4, "01:15"), 744.50)  # chega no dia seguinte
    v6 = voo("bh-sjdr", "PT-DCC", t2, em(4, "09:00"), em(4, "09:50"), 259.00)
    voo("cwb-bsb", "PR-DCD", t1, em(6, "06:40"), em(6, "08:30"), 455.00)
    print("Voos programados criados (escala validada pelo banco).")

    # --------------------------------------------------------- clientes: compras
    def compra(cliente, id_voo, forma, passageiros, pagar=True):
        codigo = proc("sp_criar_compra", cliente, id_voo, forma,
                      json.dumps(passageiros, ensure_ascii=False), Saida("codigo")).saidas["codigo"]
        if pagar:
            proc("sp_confirmar_compra", cliente, codigo)
        return codigo

    maria = {"cpf": cpf("529982247"), "nome": "Maria Souza", "data_nascimento": "1998-03-14"}
    pedro = {"cpf": cpf("246813579"), "nome": "Pedro Souza", "data_nascimento": "2012-07-02"}
    joao = {"cpf": cpf("153509460"), "nome": "João Pereira", "data_nascimento": "1987-11-23"}

    compra(MARIA, v1, "Pix", [{**maria, "numero_assento": 12}, {**pedro, "numero_assento": 13}])
    compra(JOAO, v1, "Cartão", [{**joao, "numero_assento": 1}])
    compra(MARIA, v3, "Boleto", [{**maria, "numero_assento": 5}], pagar=False)   # pendente: vence em 15 min
    # Voo de 9 lugares quase lotado: bom para demonstrar o limite de capacidade (RN11).
    grupo = [{"cpf": cpf(f"70{i}123456"), "nome": f"Passageiro Grupo {i}", "data_nascimento": "1990-01-0" + str(i),
              "numero_assento": i} for i in range(1, 8)]
    compra(JOAO, v6, "Pix", grupo)
    compra(MARIA, v8, "Cartão", [{**maria, "numero_assento": 20}])
    c_canc = compra(JOAO, v5, "Pix", [{**joao, "numero_assento": 3}], pagar=False)
    proc("sp_cancelar_compra", JOAO, c_canc)
    proc("sp_cancelar_voo", ADMIN, v8)                                          # pagas -> Reembolsada
    print("Compras criadas (pagas, pendente, cancelada e reembolsada).")

    # ------------------------------------- histórico: um voo já concluído (direto)
    t_hist = trajetos["bh-sp"]
    partida = em(-10, "07:00")
    cur.execute("""INSERT INTO VOO (codigo_trajeto, identificacao_aeronave, id_tripulacao, data_hora_partida,
                                    data_hora_chegada, status_voo, preco_base)
                   VALUES (%s, 'PR-DCA', %s, %s, %s, 'Concluído', 429.90)""",
                (t_hist, t1, partida, partida + timedelta(minutes=80)))
    v_hist = cur.lastrowid
    cur.execute("SELECT cpf FROM CLIENTE WHERE email_usuario = %s", (MARIA,))
    cur.execute("""INSERT INTO COMPRA (cpf_cliente, id_voo, data_hora_compra, forma_de_pagamento, status_compra)
                   VALUES (%s, %s, %s, 'Pix', 'Paga')""", (cur.fetchone()["cpf"], v_hist, partida - timedelta(days=20)))
    cur.execute("INSERT INTO PASSAGEM VALUES (%s, %s, %s, 8, 429.90)",
                (f"B{cur.lastrowid}-1", cur.lastrowid, maria["cpf"]))
    print("Voo histórico concluído inserido.")

    con.close()
    print(f"\nPronto. Contas de demonstração (senha {SENHA}):")
    for e in (GERENTE, ADMIN, MARIA, JOAO):
        print("  ", e)


if __name__ == "__main__":
    main()
