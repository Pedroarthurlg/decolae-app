"""Testes de ponta a ponta: aplicação Flask + MySQL real (banco povoado por povoar.py).

Rodar:  python -m pytest -v
Cada execução cria seus próprios trajetos, aeronaves, funcionários, equipes, voos
e clientes (com sufixo aleatório), então pode ser repetida sobre o mesmo banco.
Use um banco de teste se não quiser misturar estes registros com a demonstração.
"""
import random
import re
import threading
from datetime import datetime, time, timedelta

import pytest

from app import create_app
from app import repositorio as repo
from app.db import ErroNegocio
from app.util import agora

SENHA = "decolae123"


# ------------------------------------------------------------------ fixtures
@pytest.fixture(scope="session")
def app():
    return create_app({"TESTING": True, "TESTING_SEM_CSRF": True})


@pytest.fixture
def web(app):
    return app.test_client()


def entrar(web, email, senha=SENHA):
    web.post("/sair")
    return web.post("/entrar", data={"email": email, "senha": senha})


def mensagens(resposta):
    return re.findall(r'class="msg (\w+)">([^<]+)<', resposta.get_data(as_text=True))


def seguir(web, resposta):
    """Segue um redirect e devolve as mensagens exibidas."""
    assert resposta.status_code in (302, 303), resposta.get_data(as_text=True)[:500]
    return mensagens(web.get(resposta.headers["Location"]))


def gerar_cpf():
    d = [random.randint(0, 9) for _ in range(9)]
    for _ in range(2):
        s = sum(v * p for v, p in zip(d, range(len(d) + 1, 1, -1)))
        d.append(0 if s % 11 < 2 else 11 - s % 11)
    return "".join(map(str, d))


def novo_cliente(web):
    sufixo = random.randint(10**6, 10**7)
    email = f"teste{sufixo}@exemplo.com"
    r = web.post("/cadastro", data={"nome": f"Cliente {sufixo}", "email": email, "cpf": gerar_cpf(),
                                    "telefone": "(32) 90000-0000", "senha": SENHA, "senha2": SENHA})
    assert r.status_code == 302, mensagens(r)
    return email


@pytest.fixture
def cenario(app):
    """Aeronave de 4 lugares, trajeto, equipe nova e um voo daqui a ~20 dias."""
    with app.app_context():
        g, a = "gerente@decolae.com.br", "admin@decolae.com.br"
        sufixo = random.randint(1000, 9999)
        aeronave = f"PT-T{sufixo}"
        repo.salvar_aeronave(g, aeronave, "Aeronave de teste", 4)
        trajeto = repo.salvar_trajeto(g, None, f"Origem {sufixo}", f"Destino {sufixo}", "08:00", "10:00")
        pessoas = [(gerar_cpf(), c) for c in ("Piloto", "Copiloto", "Comissário", "Comissário", "Comissário")]
        for cpf, cargo in pessoas:
            repo.salvar_funcionario(g, cpf, f"{cargo} {sufixo}", cargo, 5000, None)
        equipe = repo.salvar_tripulacao(g, None, [{"cpf": c, "funcao": f} for c, f in pessoas[:4]])
        dia = (agora() + timedelta(days=20 + random.randint(0, 300))).date()
        partida = datetime.combine(dia, time(8, 0))
        voo = repo.salvar_voo(a, None, trajeto, aeronave, equipe, partida, partida + timedelta(hours=2), 300)
        return dict(aeronave=aeronave, trajeto=trajeto, equipe=equipe, pessoas=pessoas,
                    voo=voo, partida=partida, admin=a, gerente=g)


def itens(*assentos):
    return [{"cpf": gerar_cpf(), "nome": f"Passageiro {n}", "data_nascimento": "1990-05-10",
             "numero_assento": n} for n in assentos]


# --------------------------------------------------------------- landing
def test_landing_publica(web):
    web.post("/sair")
    pagina = web.get("/").get_data(as_text=True)
    assert "Do clique ao embarque" in pagina and "Próximas partidas" in pagina
    # a busca da landing exige login e preserva os filtros para depois do login
    r = web.get("/cliente/voos?destino=Recife")
    assert r.status_code == 302 and "destino%3DRecife" in r.headers["Location"]
    entrar(web, "maria@exemplo.com")
    assert web.get("/").status_code == 302                                # logado vai para sua área


def test_sessao_de_conta_apagada_volta_ao_login(web):
    """Cookie de uma conta que não existe mais (ex.: banco recriado) não pode dar erro 500."""
    with web.session_transaction() as s:
        s.update(email="naoexiste@exemplo.com", nome="Fantasma", tipo="Cliente")
    r = web.get("/cliente/voos")
    assert r.status_code == 302 and "/entrar" in r.headers["Location"]
    assert web.get("/").status_code == 200                                # sessão limpa: landing


def test_entrada_de_demonstracao(web):
    web.post("/sair")
    assert "Demonstração" in web.get("/entrar").get_data(as_text=True)
    for perfil, destino in [("Cliente", "/cliente/voos"), ("Gerente", "/gerente/"), ("Administrador", "/admin/voos")]:
        r = web.post("/entrar/demonstracao", data={"perfil": perfil})
        assert r.status_code == 302 and r.headers["Location"].endswith(destino)
        assert web.get(destino).status_code == 200
        web.post("/sair")
    assert web.post("/entrar/demonstracao", data={"perfil": "Root"}).status_code == 302   # perfil inválido


def test_formulario_de_tripulacao_por_vagas(app, web, cenario):
    entrar(web, "gerente@decolae.com.br")
    pil, cop, c1, c2, c3 = [c for c, _ in cenario["pessoas"]]
    # vagas incompletas: recusado antes do banco
    r = web.post("/gerente/tripulacoes/nova", data={"piloto": pil, "copiloto": cop, "comissarios": [c1]})
    assert ("erro", "Selecione pelo menos dois comissários.") in mensagens(r)
    # a mesma pessoa não pode ocupar duas vagas; a função vem da vaga escolhida
    r = web.post("/gerente/tripulacoes/nova", data={"piloto": pil, "copiloto": pil, "comissarios": [c1, c2]})
    assert ("erro", "O piloto e o copiloto devem ser pessoas diferentes.") in mensagens(r)
    r = web.post("/gerente/tripulacoes/nova", data={"piloto": pil, "copiloto": cop, "comissarios": [c1, c2, c3]})
    assert r.status_code == 302
    with app.app_context():
        nova = max(repo.listar_tripulacoes(), key=lambda t: t["id_tripulacao"])
        assert sorted(m["funcao_na_tripulacao"] for m in nova["membros"]) == \
            ["Comissário", "Comissário", "Comissário", "Copiloto", "Piloto"]


# ------------------------------------------------------------ autenticação
def test_login_e_permissoes(web):
    assert web.get("/cliente/voos").status_code == 302                    # sem sessão -> login
    assert entrar(web, "maria@exemplo.com", "errada").status_code == 401
    assert entrar(web, "maria@exemplo.com").status_code == 302
    assert web.get("/cliente/voos").status_code == 200
    assert web.get("/admin/voos").status_code == 403                      # RN24
    assert web.get("/gerente/").status_code == 403


def test_cadastro_publico_cria_somente_cliente(app, web):
    email = novo_cliente(web)
    with app.app_context():
        assert repo.buscar_usuario(email)["tipo_usuario"] == "Cliente"
        assert repo.dados_cliente(email)["status_cliente"] == "Ativo"      # RN14
    r = web.post("/cadastro", data={"nome": "X", "email": email, "cpf": gerar_cpf(), "telefone": "1",
                                    "senha": SENHA, "senha2": SENHA})
    assert ("erro", "Já existe uma conta com este e-mail.") in mensagens(r)


# --------------------------------------------------------------- compra
def test_fluxo_de_compra_pela_interface(web, cenario):
    novo_cliente(web)
    voo = cenario["voo"]
    dados = {"assento": ["1", "2"], "forma": "Pix"}
    for n, p in zip((1, 2), itens(1, 2)):
        dados.update({f"cpf_{n}": p["cpf"], f"nome_{n}": p["nome"], f"nascimento_{n}": p["data_nascimento"]})
    r = web.post(f"/cliente/voos/{voo}", data=dados)
    assert ("sucesso", "Reserva criada. Confirme o pagamento em até 15 minutos.") in seguir(web, r)
    codigo = int(r.headers["Location"].rsplit("/", 1)[1])
    pagina = web.get(f"/cliente/compras/{codigo}").get_data(as_text=True)
    assert "Reservada" in pagina and "R$ 600,00" in pagina                 # RN16: 2 x 300

    r = web.post(f"/cliente/compras/{codigo}/confirmar")
    assert ("sucesso", "Pagamento confirmado. Passagens emitidas!") in seguir(web, r)
    assert "Confirmada" in web.get(f"/cliente/compras/{codigo}").get_data(as_text=True)

    r = web.post(f"/cliente/compras/{codigo}/cancelar")                    # RN29
    seguir(web, r)
    assert "Reembolsada" in web.get(f"/cliente/compras/{codigo}").get_data(as_text=True)


def test_assento_capacidade_e_propriedade(app, web, cenario):
    voo = cenario["voo"]
    cliente_a, cliente_b = novo_cliente(web), novo_cliente(web)
    with app.app_context():
        codigo = repo.criar_compra(cliente_a, voo, "Pix", itens(1))
        with pytest.raises(ErroNegocio, match="Assento ja ocupado"):          # RN12
            repo.criar_compra(cliente_b, voo, "Pix", itens(1))
        with pytest.raises(ErroNegocio, match="Assento inexistente"):         # RN23
            repo.criar_compra(cliente_b, voo, "Pix", itens(5))
        with pytest.raises(ErroNegocio, match="outro cliente"):               # RN25
            repo.confirmar_compra(cliente_b, codigo)
        repo.criar_compra(cliente_b, voo, "Cartão", itens(2, 3, 4))
        assert repo.voo_detalhado(voo)["assentos_disponiveis"] == 0           # RN11/RN17
        assert voo not in [v["id_voo"] for v in repo.listar_voos_disponiveis(cliente_a)]
        repo.cancelar_compra(cliente_a, codigo)                               # libera o assento 1
        assert repo.assentos_ocupados(voo) == {2, 3, 4}


def test_reserva_concorrente_do_mesmo_assento(app, web, cenario):
    """RN32: duas compras simultâneas do mesmo assento; só uma pode vencer."""
    clientes = [novo_cliente(web) for _ in range(6)]
    resultados, barreira = [], threading.Barrier(len(clientes))

    def comprar(email):
        with app.app_context():
            barreira.wait()
            try:
                repo.criar_compra(email, cenario["voo"], "Pix", itens(3))
                resultados.append("ok")
            except ErroNegocio as e:
                resultados.append(e.mensagem)

    threads = [threading.Thread(target=comprar, args=(e,)) for e in clientes]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert resultados.count("ok") == 1, resultados
    with app.app_context():
        assert repo.assentos_ocupados(cenario["voo"]) == {3}


# ----------------------------------------------------------------- escala
def test_regras_de_escala(app, cenario):
    with app.app_context():
        a, p = cenario["admin"], cenario["partida"]
        # RN03: mesma aeronave em horário sobreposto
        g = cenario["gerente"]
        outros = [(gerar_cpf(), c) for c in ("Piloto", "Copiloto", "Comissário", "Comissário")]
        for cpf, cargo in outros:
            repo.salvar_funcionario(g, cpf, f"{cargo} extra", cargo, 5000, None)
        equipe2 = repo.salvar_tripulacao(g, None, [{"cpf": c, "funcao": f} for c, f in outros])
        with pytest.raises(ErroNegocio, match="aeronave"):
            repo.salvar_voo(a, None, cenario["trajeto"], cenario["aeronave"], equipe2,
                            p + timedelta(hours=1), p + timedelta(hours=3), 300)
        # RN09: a mesma equipe 10 h depois -> jornada 08:00..20:00+ > 12 h
        repo.salvar_aeronave(g, cenario["aeronave"] + "B", "Aeronave B", 10)
        with pytest.raises(ErroNegocio, match="Jornada superior a 12 horas"):
            repo.salvar_voo(a, None, cenario["trajeto"], cenario["aeronave"] + "B", cenario["equipe"],
                            p + timedelta(hours=10), p + timedelta(hours=12, minutes=30), 300)
        # 36 h de descanso abrem nova jornada: aceito
        assert repo.salvar_voo(a, None, cenario["trajeto"], cenario["aeronave"] + "B", cenario["equipe"],
                               p + timedelta(hours=38), p + timedelta(hours=40), 300)


def test_composicao_e_preservacao(app, cenario):
    with app.app_context():
        g = cenario["gerente"]
        cpfs = cenario["pessoas"]
        with pytest.raises(ErroNegocio, match="pelo menos quatro"):            # RN05
            repo.salvar_tripulacao(g, None, [{"cpf": c, "funcao": f} for c, f in cpfs[:3]])
        invalida = [{"cpf": cpfs[0][0], "funcao": "Piloto"}, {"cpf": cpfs[2][0], "funcao": "Copiloto"},
                    {"cpf": cpfs[3][0], "funcao": "Comissário"}, {"cpf": cpfs[4][0], "funcao": "Comissário"}]
        with pytest.raises(ErroNegocio, match="incompativel"):                 # RN06
            repo.salvar_tripulacao(g, None, invalida)
        with pytest.raises(ErroNegocio, match="historico"):                    # RN19
            repo.salvar_trajeto(g, cenario["trajeto"], "Outra", "Cidade", "09:00", "11:00")
        with pytest.raises(ErroNegocio, match="crie outra tripulacao"):         # RN20
            repo.salvar_tripulacao(g, cenario["equipe"], [{"cpf": c, "funcao": f} for c, f in cpfs[:4]])
        with pytest.raises(ErroNegocio, match="utilizado"):                    # RN33
            repo.excluir_recurso(g, "Aeronave", cenario["aeronave"])


def test_cancelamento_do_voo_reembolsa(app, web, cenario):
    cliente = novo_cliente(web)
    with app.app_context():
        pago = repo.criar_compra(cliente, cenario["voo"], "Pix", itens(1))
        repo.confirmar_compra(cliente, pago)
        pendente = repo.criar_compra(cliente, cenario["voo"], "Boleto", itens(2))
        repo.cancelar_voo(cenario["admin"], cenario["voo"])                     # RN30
        estados = {c["codigo_compra"]: c["status_compra"] for c in repo.listar_compras(cliente)}
        assert estados == {pago: "Reembolsada", pendente: "Cancelada"}
        with pytest.raises(ErroNegocio, match="indisponivel"):                  # RN31
            repo.criar_compra(cliente, cenario["voo"], "Pix", itens(3))


def test_paginas_por_perfil(web):
    rotas = {
        "maria@exemplo.com": ["/cliente/voos", "/cliente/compras"],
        "gerente@decolae.com.br": ["/gerente/", "/gerente/trajetos", "/gerente/aeronaves",
                                   "/gerente/funcionarios", "/gerente/tripulacoes", "/gerente/trajetos/novo"],
        "admin@decolae.com.br": ["/admin/voos", "/admin/voos/novo", "/admin/escalas", "/admin/relatorios"],
    }
    for email, urls in rotas.items():
        entrar(web, email)
        for url in urls:
            assert web.get(url).status_code == 200, url
