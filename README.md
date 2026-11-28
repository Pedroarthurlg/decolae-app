# Decolaê — camada de aplicação

Aplicação web em **Python + Flask** sobre o banco `decolae` (MySQL 8.4 / InnoDB) do
Trabalho Prático de Banco de Dados (UFSJ, 2026/2). Atende os três perfis do enunciado
(Cliente, Gerente e Administrador) e funciona também no celular (layout responsivo +
manifesto para "Adicionar à tela inicial").

## Como rodar

```bash
# 1. Banco: execute, nesta ordem, numa conexão administrativa (Workbench ou CLI)
mysql -u root -p < sql/01_tabelas.sql
mysql -u root -p < sql/02_views.sql
mysql -u root -p < sql/03_procedures.sql
mysql -u root -p < sql/04_conta_aplicacao.sql      # cria o usuário decolae_app

# 2. Python (3.10+)
python -m venv .venv && source .venv/bin/activate   # Windows: .venv\Scripts\activate
pip install -r requirements.txt
cp .env.example .env                                # ajuste a senha de root em DECOLAE_ADMIN_PASSWORD

# 3. Dados de demonstração (uma vez, com o banco recém-criado)
python povoar.py

# 4. Servidor
python run.py            # http://localhost:5000  (no celular: http://IP-do-PC:5000)
```

Contas de demonstração (senha `decolae123`):

| Perfil | E-mail |
|---|---|
| Gerente | gerente@decolae.com.br |
| Administrador | admin@decolae.com.br |
| Cliente | maria@exemplo.com, joao@exemplo.com |

Na tela de login há também os botões de **Demonstração** (Cliente, Gerente, Administrador), que
entram direto nessas contas, sem digitar senha. Para escondê-los, use `DECOLAE_DEMO=0` no `.env`;
a rota `/entrar/demonstracao` passa a responder 404.

Para recomeçar do zero: `DROP DATABASE decolae;` e repita os passos 1 e 3.

## Arquitetura

```
navegador ──HTTP──► rotas/ (Flask blueprints)  ──► repositorio.py ──► db.py ──► MySQL
                    auth · cliente · gerente · admin    único lugar     conexão,   views +
                    autorização por perfil (RN24)       com SQL         CALL, erros procedures
```

| Arquivo | Papel |
|---|---|
| `app/db.py` | Conexão por requisição (`autocommit`, mesmo `sql_mode`/fuso dos scripts), `chamar()` para procedures com OUT/INOUT e vários result sets, tradução de erros do MySQL para mensagens de tela. |
| `app/repositorio.py` | Uma função por operação. **Toda escrita é uma procedure pública**; consultas diretas só para leitura. |
| `app/rotas/*.py` | Rotas de cada perfil. Validam formato dos campos (para mensagens amigáveis) e delegam as regras ao banco. |
| `app/util.py` | Relógio UTC-03:00 igual ao do banco, filtros de formatação, decorador `exige_perfil`. |
| `sql/04_conta_aplicacao.sql` | Usuário `decolae_app` com `SELECT` + `EXECUTE` nas 16 procedures públicas; nenhum INSERT/UPDATE/DELETE direto. |
| `povoar.py` | Preparação inicial: contas internas (RN24) e dados de demonstração criados **pelas procedures**. |
| `tests/test_fluxos.py` | Testes de ponta a ponta contra o MySQL real, incluindo disputa concorrente de assento. |

### O que fica em cada camada

* **Banco (procedures/views)**: todas as regras de negócio. A aplicação nunca decide sozinha
  se um voo tem conflito, se a jornada passou de 12 h ou se o assento está livre; ela chama
  a procedure e mostra a mensagem do `SIGNAL` quando a operação é recusada.
* **Aplicação**: autenticação (hash da senha com `werkzeug.security`, verificado só aqui, já
  que `_exigir_perfil` não confere senha), sessão, autorização por perfil, proteção CSRF dos
  formulários e o `p_ator` enviado às procedures, sempre tirado da sessão e nunca do formulário.

### Leituras que as procedures não cobrem

As procedures só listam voos disponíveis e compras do cliente. Por isso a aplicação faz `SELECT`
direto para: login, catálogos do gerente (trajetos, aeronaves, funcionários, tripulações),
mapa de assentos (`vw_passagem ... WHERE ocupa_assento`), voos de todos os estados no painel do
administrador, escalas e relatórios. Os filtros de origem/destino/data da busca são aplicados
sobre o resultado de `sp_listar_voos`, que não recebe filtros.

## Funcionalidades por perfil

**Visitante (landing page em `/`)**: apresentação da Decolaê com busca de voos, cartão de
embarque da próxima partida, próximas partidas, destinos em oferta com o menor preço, "como
funciona", vantagens, dúvidas frequentes e chamadas para criar conta. Os voos, destinos e números
vêm do banco (`vw_voo_disponibilidade`, mesmo critério de `sp_listar_voos`). Ao buscar ou clicar
num voo, o visitante faz login e volta para a busca com os filtros preservados. Quem já está
logado vai direto para sua área.

**Cliente** — buscar voos (origem, destino, data); mapa de assentos com disponível/selecionado/ocupado;
reserva com vários passageiros (botão "Sou eu"); compra pendente com contagem regressiva dos 15 min;
confirmação do pagamento simulado; cancelamento integral (reembolso se paga); histórico de compras.

**Gerente** — painel com indicadores; CRUD de trajetos, aeronaves, funcionários (com vínculo opcional a
conta interna) e tripulações. A tripulação é montada por vagas: Piloto (só cargo Piloto), Copiloto
(cargo Copiloto ou Piloto) e Comissários (pelo menos 2). A função de cada integrante vem da vaga, sem
precisar escolhê-la de novo. Itens já usados em
voos não são editados: o botão **Duplicar** cria um novo registro (RN19/RN20).

**Administrador** — voos por situação (programado/concluído/cancelado) com ocupação e receita; criação e
edição (o horário do trajeto preenche partida e chegada, inclusive chegada no dia seguinte); cancelar
(reembolsa pagas) e concluir; atualizar reservas vencidas; **Escalas** com as jornadas de cada profissional
em todas as equipes; **Relatórios** de receita por estado e por rota (RN16).

## Roteiro sugerido para a apresentação

1. **Cliente (maria@exemplo.com)**: reservar 2 assentos no voo BH → SP, mostrar o prazo, confirmar.
   Em outra aba, com joao@exemplo.com, tentar o mesmo assento → *Assento ja ocupado por outra compra*.
2. **Capacidade**: o voo BH → São João del-Rei (Grand Caravan, 9 lugares) tem 7 ocupados; comprar 2 e
   ver o voo sumir da busca.
3. **Administrador**: criar voo com a aeronave PR-DCA no mesmo horário do voo #1 → *Conflito de horario
   da aeronave*. Criar um voo para a tripulação #1 no dia do voo #1 às 18:00 → *Jornada superior a 12
   horas*. Abrir **Escalas** e mostrar Carlos Almeida em duas equipes.
4. **Gerente**: tentar editar um trajeto com voos (bloqueado) e usar **Duplicar**; montar tripulação com
   só 1 comissário → recusada.

Para alternar rapidamente entre os perfis durante a apresentação, use **Sair** e os botões de
**Demonstração** na tela de login.
5. **Cancelar voo** como administrador e voltar como cliente para ver a compra *Reembolsada*.

## Testes

```bash
python -m pytest -v
```

Treze testes cobrem a landing page, entrada de demonstração, formulário de tripulação, login e permissões, cadastro público, compra completa pela interface, assento
repetido/inexistente/de outro cliente, capacidade, **6 compras simultâneas do mesmo assento (só uma
vence)**, conflito de aeronave, jornada de 12 h e descanso de 36 h, composição da tripulação,
preservação de histórico e cancelamento de voo com reembolso. Os testes criam registros próprios; se
quiser manter a demonstração limpa, rode-os antes do `povoar.py` final ou em outro banco.
