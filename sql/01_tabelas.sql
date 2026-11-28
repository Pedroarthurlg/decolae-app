-- DECOLAÊ — ARQUIVO 1/3: TABELAS E ÍNDICES
-- Cria o banco, 11 tabelas, suas restrições e 4 índices adicionais.
-- Ordem de execução: 01_tabelas.sql -> 02_views.sql -> 03_procedures.sql.
-- Versão comentada; os comandos de criação foram preservados.

-- PK identifica registros; FK liga tabelas; UNIQUE impede repetição da chave;
-- CHECK exige condições sobre os valores; NOT NULL exige preenchimento.
-- As PKs e as restrições UNIQUE também possuem índices. O InnoDB pode criar
-- índices de apoio para FKs quando ainda não existir um índice adequado.
-- Os quatro CREATE INDEX abaixo são índices adicionais escolhidos no projeto.
-- Decolaê — MySQL 8.4 / InnoDB
-- Execute em uma conexão administrativa, com interrupção no primeiro erro.
-- A instalação cria um banco NOVO chamado decolae. Não há DROP DATABASE.
-- Datas de negócio: referência fixa UTC-03:00, conforme o projeto.
-- Configura a comunicação desta conexão para utf8mb4 e a collation informada.
-- Isso é distinto do padrão de armazenamento definido em CREATE DATABASE.
SET NAMES utf8mb4 COLLATE utf8mb4_0900_as_cs;
-- Define explicitamente os modos SQL desta sessão, substituindo os anteriores.
-- STRICT_TRANS_TABLES torna mais rigoroso o tratamento de dados inválidos nas
-- tabelas transacionais; os demais modos tratam datas zero, divisão por zero
-- e substituição de engine. O conjunto é o mesmo do script original.
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
-- Define UTC-03:00 para a sessão. Nas regras temporais abaixo, o instante
-- atual é calculado explicitamente por UTC_TIMESTAMP() - INTERVAL 3 HOUR.
-- Esse cálculo explícito não depende do fuso configurado na conexão.
SET SESSION time_zone = '-03:00';
-- Cria o banco com texto Unicode e comparação sensível a acentos e a maiúsculas.
-- Esses padrões são herdados quando a tabela ou coluna não define outros.
-- A criação é para um banco novo: o script não apaga nem recria banco existente.
CREATE DATABASE decolae CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_as_cs;
-- Seleciona o banco no qual os objetos seguintes serão criados.
USE decolae;

-- ======================================================================
-- TABLE: USUARIO
-- Armazena as contas e seus perfis: Cliente, Gerente ou Administrador.
-- O e-mail é a PK e usa comparação sem distinguir maiúsculas/minúsculas e
-- acentos. A senha deve chegar como hash; a tabela não calcula esse hash.
-- Os CHECKs validam perfil, nome, tamanho mínimo do hash e formato básico do e-mail.
-- ======================================================================
CREATE TABLE USUARIO (
  email VARCHAR(254) COLLATE utf8mb4_0900_ai_ci NOT NULL,
  nome VARCHAR(120) NOT NULL,
  senha_hash VARCHAR(255) NOT NULL,
  tipo_usuario VARCHAR(20) NOT NULL,
  PRIMARY KEY (email),
  CONSTRAINT ck_usuario_1 CHECK (tipo_usuario IN ('Cliente','Gerente','Administrador')),
  CONSTRAINT ck_usuario_2 CHECK (CHAR_LENGTH(TRIM(nome)) > 0),
  CONSTRAINT ck_usuario_3 CHECK (CHAR_LENGTH(senha_hash) >= 20),
  CONSTRAINT ck_usuario_4 CHECK (email LIKE '%_@_%._%'),
  CONSTRAINT ck_usuario_5 CHECK (CHAR_LENGTH(email)=CHAR_LENGTH(TRIM(email)))
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: PASSAGEIRO
-- Armazena quem efetivamente viaja; pode ser uma pessoa diferente do comprador.
-- CPF é texto para preservar zeros à esquerda. O CHECK exige 11 algarismos,
-- mas não implementa o cálculo dos dígitos verificadores do CPF.
-- O mesmo passageiro pode aparecer em bilhetes de compras diferentes.
-- ======================================================================
CREATE TABLE PASSAGEIRO (
  cpf CHAR(11) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  nome VARCHAR(120) NOT NULL,
  data_nascimento DATE NOT NULL,
  PRIMARY KEY (cpf),
  CONSTRAINT ck_passageiro_1 CHECK (cpf REGEXP '^[0-9]{11}$'),
  CONSTRAINT ck_passageiro_2 CHECK (CHAR_LENGTH(TRIM(nome)) > 0)
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: TRAJETO
-- Define origem, destino e horários previstos de uma rota reutilizável.
-- Os horários são TIME; as datas e horas concretas de cada viagem ficam em VOO.
-- O código numérico é gerado por AUTO_INCREMENT.
-- ======================================================================
CREATE TABLE TRAJETO (
  codigo_trajeto INT NOT NULL AUTO_INCREMENT,
  local_embarque VARCHAR(100) NOT NULL,
  local_chegada VARCHAR(100) NOT NULL,
  horario_partida TIME NOT NULL,
  horario_chegada TIME NOT NULL,
  PRIMARY KEY (codigo_trajeto),
  CONSTRAINT ck_trajeto_1 CHECK (CHAR_LENGTH(TRIM(local_embarque)) > 0),
  CONSTRAINT ck_trajeto_2 CHECK (CHAR_LENGTH(TRIM(local_chegada)) > 0),
  CONSTRAINT ck_trajeto_3 CHECK (horario_partida >= '00:00:00' AND horario_partida < '24:00:00'),
  CONSTRAINT ck_trajeto_4 CHECK (horario_chegada >= '00:00:00' AND horario_chegada < '24:00:00')
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: AERONAVE
-- Registra identificação, modelo e capacidade de cada aeronave.
-- O CHECK impede capacidade nula ou negativa. A agenda e a ocupação de um voo
-- são verificadas nas procedures, pois dependem de outros registros.
-- ======================================================================
CREATE TABLE AERONAVE (
  identificacao VARCHAR(20) NOT NULL,
  modelo VARCHAR(60) NOT NULL,
  numero_assentos INT NOT NULL,
  PRIMARY KEY (identificacao),
  CONSTRAINT ck_aeronave_1 CHECK (numero_assentos > 0),
  CONSTRAINT ck_aeronave_2 CHECK (CHAR_LENGTH(TRIM(identificacao)) > 0),
  CONSTRAINT ck_aeronave_3 CHECK (CHAR_LENGTH(TRIM(modelo)) > 0)
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: TRIPULACAO
-- Identifica uma equipe. Os seus integrantes não ficam nesta tabela:
-- eles são registrados na associação TRIPULACAO_FUNCIONARIO.
-- ======================================================================
CREATE TABLE TRIPULACAO (
  id_tripulacao INT NOT NULL AUTO_INCREMENT,
  PRIMARY KEY (id_tripulacao)
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: CLIENTE
-- Complementa a conta USUARIO com CPF, telefone, data de cadastro e estado.
-- A FK exige uma conta existente; UNIQUE evita vincular a mesma conta a dois
-- clientes. A exigência do perfil Cliente é feita no fluxo de cadastro.
-- ======================================================================
CREATE TABLE CLIENTE (
  cpf CHAR(11) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  email_usuario VARCHAR(254) COLLATE utf8mb4_0900_ai_ci NOT NULL,
  telefone VARCHAR(20) NOT NULL,
  data_de_cadastro DATE NOT NULL,
  status_cliente VARCHAR(15) NOT NULL,
  PRIMARY KEY (cpf),
  CONSTRAINT uq_cliente_email_usuario UNIQUE (email_usuario),
  CONSTRAINT fk_cliente_email_usuario FOREIGN KEY (email_usuario) REFERENCES USUARIO (email),
  CONSTRAINT ck_cliente_1 CHECK (cpf REGEXP '^[0-9]{11}$'),
  CONSTRAINT ck_cliente_2 CHECK (status_cliente IN ('Ativo','Suspenso','Bloqueado')),
  CONSTRAINT ck_cliente_3 CHECK (CHAR_LENGTH(TRIM(telefone)) > 0)
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: FUNCIONARIO
-- Registra os profissionais que podem compor tripulações.
-- O vínculo com uma conta interna é opcional; quando preenchido, a FK exige
-- conta existente e UNIQUE evita repeti-la em outro funcionário.
-- A compatibilidade entre cargo e função é verificada pelas procedures.
-- ======================================================================
CREATE TABLE FUNCIONARIO (
  cpf CHAR(11) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  nome VARCHAR(120) NOT NULL,
  cargo VARCHAR(50) NOT NULL,
  salario DECIMAL(10,2) NOT NULL,
  email_usuario VARCHAR(254) COLLATE utf8mb4_0900_ai_ci NULL,
  PRIMARY KEY (cpf),
  CONSTRAINT uq_funcionario_email_usuario UNIQUE (email_usuario),
  CONSTRAINT fk_funcionario_email_usuario FOREIGN KEY (email_usuario) REFERENCES USUARIO (email),
  CONSTRAINT ck_funcionario_1 CHECK (cpf REGEXP '^[0-9]{11}$'),
  CONSTRAINT ck_funcionario_2 CHECK (salario >= 0),
  CONSTRAINT ck_funcionario_3 CHECK (CHAR_LENGTH(TRIM(nome)) > 0),
  CONSTRAINT ck_funcionario_4 CHECK (CHAR_LENGTH(TRIM(cargo)) > 0)
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: TRIPULACAO_FUNCIONARIO
-- Representa a relação entre equipes e funcionários, com a função de cada um.
-- A PK composta impede repetir a mesma pessoa na mesma equipe.
-- As FKs exigem equipe e funcionário existentes. A quantidade de profissionais
-- de cada função é validada por _validar_composicao.
-- ======================================================================
CREATE TABLE TRIPULACAO_FUNCIONARIO (
  id_tripulacao INT NOT NULL,
  cpf_funcionario CHAR(11) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  funcao_na_tripulacao VARCHAR(15) NOT NULL,
  PRIMARY KEY (id_tripulacao, cpf_funcionario),
  CONSTRAINT fk_tripulacao_funcionario_id_tripulacao FOREIGN KEY (id_tripulacao) REFERENCES TRIPULACAO (id_tripulacao),
  CONSTRAINT fk_tripulacao_funcionario_cpf_funcionario FOREIGN KEY (cpf_funcionario) REFERENCES FUNCIONARIO (cpf),
  CONSTRAINT ck_tripulacao_funcionario_1 CHECK (funcao_na_tripulacao IN ('Piloto','Copiloto','Comissário'))
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: VOO
-- Representa uma viagem concreta, com trajeto, aeronave, equipe e datas.
-- DATETIME permite que a chegada seja em outro dia. Os CHECKs exigem chegada
-- posterior à partida, preço não negativo e um estado permitido.
-- Partida futura, conflitos de agenda e jornadas são regras das procedures.
-- ======================================================================
CREATE TABLE VOO (
  id_voo INT NOT NULL AUTO_INCREMENT,
  codigo_trajeto INT NOT NULL,
  identificacao_aeronave VARCHAR(20) NOT NULL,
  id_tripulacao INT NOT NULL,
  data_hora_partida DATETIME NOT NULL,
  data_hora_chegada DATETIME NOT NULL,
  status_voo VARCHAR(15) NOT NULL,
  preco_base DECIMAL(10,2) NOT NULL,
  PRIMARY KEY (id_voo),
  CONSTRAINT fk_voo_codigo_trajeto FOREIGN KEY (codigo_trajeto) REFERENCES TRAJETO (codigo_trajeto),
  CONSTRAINT fk_voo_identificacao_aeronave FOREIGN KEY (identificacao_aeronave) REFERENCES AERONAVE (identificacao),
  CONSTRAINT fk_voo_id_tripulacao FOREIGN KEY (id_tripulacao) REFERENCES TRIPULACAO (id_tripulacao),
  CONSTRAINT ck_voo_1 CHECK (data_hora_chegada > data_hora_partida),
  CONSTRAINT ck_voo_2 CHECK (preco_base >= 0),
  CONSTRAINT ck_voo_3 CHECK (status_voo IN ('Programado','Concluído','Cancelado'))
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: COMPRA
-- Registra o comprador, o voo, o instante da reserva, a forma de pagamento
-- e o estado da operação. Todas as passagens de uma compra são do mesmo voo.
-- O total não é duplicado aqui: vw_compra soma os preços dos bilhetes.
-- Paga e Reembolsada representam pagamento e reembolso simulados no projeto.
-- ======================================================================
CREATE TABLE COMPRA (
  codigo_compra INT NOT NULL AUTO_INCREMENT,
  cpf_cliente CHAR(11) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  id_voo INT NOT NULL,
  data_hora_compra DATETIME NOT NULL,
  forma_de_pagamento VARCHAR(20) NOT NULL,
  status_compra VARCHAR(15) NOT NULL,
  PRIMARY KEY (codigo_compra),
  CONSTRAINT fk_compra_cpf_cliente FOREIGN KEY (cpf_cliente) REFERENCES CLIENTE (cpf),
  CONSTRAINT fk_compra_id_voo FOREIGN KEY (id_voo) REFERENCES VOO (id_voo),
  CONSTRAINT ck_compra_1 CHECK (status_compra IN ('Pendente','Paga','Cancelada','Reembolsada')),
  CONSTRAINT ck_compra_2 CHECK (forma_de_pagamento IN ('Pix','Cartão','Boleto'))
) ENGINE=InnoDB;

-- ======================================================================
-- TABLE: PASSAGEM
-- Registra cada bilhete, seu passageiro, assento e preço histórico.
-- O voo é obtido por COMPRA. Alterar o preço-base do voo não altera este preço.
-- UNIQUE (codigo_compra, numero_assento) evita assento repetido na mesma compra.
-- A disputa do mesmo assento entre compras diferentes é validada nas procedures,
-- considerando apenas compras pagas ou reservas ainda válidas.
-- ======================================================================
CREATE TABLE PASSAGEM (
  codigo_bilhete VARCHAR(20) NOT NULL,
  codigo_compra INT NOT NULL,
  cpf_passageiro CHAR(11) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  numero_assento INT NOT NULL,
  preco DECIMAL(10,2) NOT NULL,
  PRIMARY KEY (codigo_bilhete),
  CONSTRAINT fk_passagem_codigo_compra FOREIGN KEY (codigo_compra) REFERENCES COMPRA (codigo_compra),
  CONSTRAINT fk_passagem_cpf_passageiro FOREIGN KEY (cpf_passageiro) REFERENCES PASSAGEIRO (cpf),
  CONSTRAINT uq_passagem_compra_assento UNIQUE (codigo_compra, numero_assento),
  CONSTRAINT ck_passagem_1 CHECK (numero_assento > 0),
  CONSTRAINT ck_passagem_2 CHECK (preco >= 0)
) ENGINE=InnoDB;


-- ÍNDICES ADICIONAIS
-- Oferecem caminhos de busca; o otimizador decide se e como utilizá-los.
-- A ordem das colunas importa: as primeiras colunas orientam os acessos.
-- Não são UNIQUE e não proíbem, por si só, sobreposição de voos ou de assentos.
-- Para medir o uso em uma consulta concreta, examine seu plano com EXPLAIN.
-- ======================================================================
-- INDEX: ix_voo_aeronave_periodo
-- Começa pela aeronave e inclui estado e limites de horário do voo.
-- Pode auxiliar as buscas dos voos de uma aeronave durante a validação de
-- conflitos em _validar_escala. A regra de não sobrepor horários está na rotina.
-- ======================================================================
CREATE INDEX ix_voo_aeronave_periodo ON VOO (identificacao_aeronave, status_voo, data_hora_partida, data_hora_chegada);
-- ======================================================================
-- INDEX: ix_voo_tripulacao_periodo
-- Começa pela tripulação, seguida do estado e dos horários.
-- Pode apoiar consultas de agenda e os acessos aos voos vinculados a uma equipe.
-- Complementa o caminho iniciado pelo funcionário na associação de integrantes.
-- ======================================================================
CREATE INDEX ix_voo_tripulacao_periodo ON VOO (id_tripulacao, status_voo, data_hora_partida, data_hora_chegada);
-- ======================================================================
-- INDEX: ix_composicao_funcionario
-- Permite procurar as tripulações a partir do CPF de um funcionário.
-- A PK da associação começa por id_tripulacao; este índice fornece o caminho
-- inverso, utilizado para reunir a agenda de uma pessoa em equipes diferentes.
-- ======================================================================
CREATE INDEX ix_composicao_funcionario ON TRIPULACAO_FUNCIONARIO (cpf_funcionario, id_tripulacao);
-- ======================================================================
-- INDEX: ix_compra_voo_estado_data
-- Organiza o acesso primeiro pelo voo, depois pelo estado e pela data da compra.
-- Pode auxiliar a procura de reservas Pendentes vencidas de um voo específico
-- e a apuração das compras associadas a esse voo.
-- ======================================================================
CREATE INDEX ix_compra_voo_estado_data ON COMPRA (id_voo, status_compra, data_hora_compra);

