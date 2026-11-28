-- DECOLAÊ — ARQUIVO 3/3: PROCEDURES
-- Requer a execução bem-sucedida de 01_tabelas.sql e 02_views.sql.
-- Cria as 4 rotinas internas e as 16 procedures públicas.
-- Ordem de execução: 01_tabelas.sql -> 02_views.sql -> 03_procedures.sql.

-- Repete as configurações para permitir a execução em outra conexão.
SET NAMES utf8mb4 COLLATE utf8mb4_0900_as_cs;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
SET SESSION time_zone = '-03:00';
USE decolae;

-- PROCEDURES: CONVENÇÕES E CONTROLE DA EXECUÇÃO
-- DELIMITER é uma instrução do cliente SQL: permite usar ; dentro de BEGIN/END
-- sem encerrar antes do tempo a definição. Cada rotina termina com END$$.
-- IN recebe dados; OUT devolve dados; INOUT recebe e pode devolver outro valor.
-- p_ identifica parâmetros e v_ identifica variáveis locais, por convenção.
-- SELECT ... INTO guarda um resultado em variável; SELECT sem INTO devolve linhas.
-- SIGNAL SQLSTATE '45000' gera um erro de negócio com a mensagem informada.
-- SQL SECURITY DEFINER executa o corpo com os privilégios do definidor.
-- O prefixo _ não cria segurança sozinho: a conta da aplicação deve receber
-- EXECUTE somente nas rotinas públicas necessárias, sem escrita direta nas tabelas.
-- p_ator deve vir da sessão autenticada pelo backend: consultar seu perfil no
-- banco não verifica uma senha nem autentica, sozinho, quem informou o e-mail.
-- As operações públicas de escrita abaixo controlam a própria transação:
-- devem ser chamadas fora de uma transação já iniciada pela aplicação.
-- As garantias de assentos e agenda dependem do uso coordenado destas rotinas.
DELIMITER $$

-- Rotinas com prefixo _ são privadas; não conceder EXECUTE à aplicação.
-- ======================================================================
-- PROCEDURE: _exigir_perfil
-- Rotina interna para conferir a existência da conta e, opcionalmente, seu perfil.
-- Recebe p_email e p_perfil; se p_perfil for NULL, aceita qualquer perfil existente.
-- Não verifica senha e não consulta o estado Ativo/Suspenso/Bloqueado do CLIENTE.
-- Em falha, gera SIGNAL e interrompe a operação chamadora.
-- ======================================================================
CREATE PROCEDURE _exigir_perfil(IN p_email VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_perfil VARCHAR(20))
SQL SECURITY DEFINER
BEGIN
    DECLARE v_tipo VARCHAR(20);
    -- MAX faz a consulta produzir NULL quando não encontra a conta.
    -- Como email é único, há no máximo um perfil correspondente.
    SELECT MAX(tipo_usuario) INTO v_tipo FROM USUARIO WHERE email = p_email;
    IF v_tipo IS NULL OR (p_perfil IS NOT NULL AND v_tipo <> p_perfil) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Conta inexistente ou perfil sem permissao para esta operacao.';
    END IF;
END$$

-- ======================================================================
-- PROCEDURE: _validar_composicao
-- Rotina interna para verificar os integrantes de uma tripulação (p_id).
-- Exige exatamente 1 piloto, exatamente 1 copiloto e pelo menos 2 comissários.
-- Pela política do projeto, cargo Piloto pode exercer Piloto ou Copiloto;
-- cargo Copiloto pode exercer Copiloto; cargo Comissário exerce Comissário.
-- Qualquer quantidade ou combinação incompatível gera erro.
-- ======================================================================
CREATE PROCEDURE _validar_composicao(IN p_id INT)
SQL SECURITY DEFINER
BEGIN
    DECLARE v_total INT; DECLARE v_pilotos INT; DECLARE v_copilotos INT; DECLARE v_comissarios INT;
    -- COUNT conta integrantes; as somas de comparações contam cada função.
    SELECT COUNT(*), COALESCE(SUM(funcao_na_tripulacao='Piloto'),0),
           COALESCE(SUM(funcao_na_tripulacao='Copiloto'),0), COALESCE(SUM(funcao_na_tripulacao='Comissário'),0)
      INTO v_total,v_pilotos,v_copilotos,v_comissarios
      FROM TRIPULACAO_FUNCIONARIO WHERE id_tripulacao=p_id;
    IF v_total < 4 OR v_pilotos<>1 OR v_copilotos<>1 OR v_comissarios<2 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Tripulacao exige um piloto, um copiloto e pelo menos dois comissarios.';
    END IF;
    -- Procura qualquer integrante cuja função não seja compatível com seu cargo.
    IF EXISTS (
        SELECT 1 FROM TRIPULACAO_FUNCIONARIO tf JOIN FUNCIONARIO f ON f.cpf=tf.cpf_funcionario
        WHERE tf.id_tripulacao=p_id AND NOT (
            (tf.funcao_na_tripulacao='Piloto' AND f.cargo='Piloto') OR
            (tf.funcao_na_tripulacao='Copiloto' AND f.cargo IN ('Piloto','Copiloto')) OR
            (tf.funcao_na_tripulacao='Comissário' AND f.cargo='Comissário')
        )
    ) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Funcao incompativel com o cargo do funcionario.'; END IF;
END$$

-- ======================================================================
-- PROCEDURE: _validar_ocupacao
-- Rotina interna que valida os bilhetes ativos do voo recebido em p_voo.
-- Confere capacidade total, número de assento dentro do intervalo da aeronave
-- e ausência de assento duplicado entre compras que ainda ocupam lugar.
-- Reservas vencidas e compras canceladas/reembolsadas são ignoradas pela view.
-- O chamador deve coordenar a concorrência bloqueando a linha do voo.
-- ======================================================================
CREATE PROCEDURE _validar_ocupacao(IN p_voo INT)
SQL SECURITY DEFINER
BEGIN
    DECLARE v_capacidade INT; DECLARE v_ocupados INT;
    -- Obtém a capacidade da aeronave atualmente associada ao voo.
    SELECT a.numero_assentos INTO v_capacidade FROM VOO v JOIN AERONAVE a ON a.identificacao=v.identificacao_aeronave WHERE v.id_voo=p_voo;
    -- Conta apenas os bilhetes para os quais vw_passagem indica ocupa_assento verdadeiro.
    SELECT COUNT(*) INTO v_ocupados FROM vw_passagem WHERE id_voo=p_voo AND ocupa_assento;
    IF v_ocupados > v_capacidade THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Capacidade do voo excedida.'; END IF;
    IF EXISTS (SELECT 1 FROM vw_passagem WHERE id_voo=p_voo AND ocupa_assento AND (numero_assento<1 OR numero_assento>v_capacidade)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Assento inexistente na aeronave.';
    END IF;
    -- GROUP BY reúne cada assento; HAVING COUNT(*) > 1 detecta repetição entre
    -- bilhetes ativos, inclusive quando pertencem a compras diferentes.
    IF EXISTS (SELECT numero_assento FROM vw_passagem WHERE id_voo=p_voo AND ocupa_assento GROUP BY numero_assento HAVING COUNT(*)>1) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Assento ja ocupado por outra compra.';
    END IF;
END$$

-- ======================================================================
-- PROCEDURE: _validar_escala
-- Rotina interna que valida a escala do voo recebido em p_voo.
-- Confere a composição, a ausência de sobreposição da aeronave e dos funcionários
-- e o limite de jornada do projeto: no máximo 12 horas, com nova jornada após
-- descanso de pelo menos 36 horas. Analisa os integrantes também em outras equipes.
-- As pausas entre voos do mesmo bloco contam na duração da jornada.
-- ======================================================================
CREATE PROCEDURE _validar_escala(IN p_voo INT)
SQL SECURITY DEFINER
BEGIN
    DECLARE v_tripulacao INT; DECLARE v_invalidos INT;
    SELECT id_tripulacao INTO v_tripulacao FROM VOO WHERE id_voo=p_voo;
    -- Reutiliza primeiro a validação da equipe selecionada para o voo.
    CALL _validar_composicao(v_tripulacao);
    -- Dois intervalos se sobrepõem quando cada partida é anterior à chegada do outro.
    -- O encontro exato chegada = próxima partida não é sobreposição neste modelo.
    -- Voos cancelados são excluídos dessa disputa de aeronave.
    IF EXISTS (
        SELECT 1 FROM VOO atual JOIN VOO outro
          ON outro.identificacao_aeronave=atual.identificacao_aeronave AND outro.id_voo<>atual.id_voo
        WHERE atual.id_voo=p_voo AND outro.status_voo<>'Cancelado'
          AND atual.data_hora_partida<outro.data_hora_chegada AND outro.data_hora_partida<atual.data_hora_chegada
    ) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Conflito de horario da aeronave.'; END IF;
    -- CTEs são resultados nomeados desta instrução, não tabelas permanentes.
    -- agenda reúne os voos não cancelados de cada integrante, inclusive em outras
    -- equipes. LAG recupera a chegada anterior na ordem de partida e ID de voo.
    -- PARTITION BY separa a análise por funcionário; a comparação detecta sobreposição.
    WITH agenda AS (
        SELECT tf.cpf_funcionario,v.id_voo,v.data_hora_partida,v.data_hora_chegada
        FROM TRIPULACAO_FUNCIONARIO tf JOIN VOO v ON v.id_tripulacao=tf.id_tripulacao
        WHERE v.status_voo<>'Cancelado' AND tf.cpf_funcionario IN
            (SELECT cpf_funcionario FROM TRIPULACAO_FUNCIONARIO WHERE id_tripulacao=v_tripulacao)
    ), anterior AS (
        SELECT agenda.*,LAG(data_hora_chegada) OVER(PARTITION BY cpf_funcionario ORDER BY data_hora_partida,id_voo) AS chegada_anterior FROM agenda
    ) SELECT COUNT(*) INTO v_invalidos FROM anterior WHERE chegada_anterior>data_hora_partida;
    IF v_invalidos>0 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Conflito de horario de funcionario.'; END IF;
    -- Repete a agenda para formar blocos de jornada por pessoa.
    -- Ausência de voo anterior ou intervalo de pelo menos 129600 s (36 h) abre bloco.
    -- A soma acumulada das marcações produz o identificador de cada jornada.
    WITH agenda AS (
        SELECT tf.cpf_funcionario,v.id_voo,v.data_hora_partida,v.data_hora_chegada
        FROM TRIPULACAO_FUNCIONARIO tf JOIN VOO v ON v.id_tripulacao=tf.id_tripulacao
        WHERE v.status_voo<>'Cancelado' AND tf.cpf_funcionario IN
            (SELECT cpf_funcionario FROM TRIPULACAO_FUNCIONARIO WHERE id_tripulacao=v_tripulacao)
    ), anterior AS (
        SELECT agenda.*,LAG(data_hora_chegada) OVER(PARTITION BY cpf_funcionario ORDER BY data_hora_partida,id_voo) AS chegada_anterior FROM agenda
    ), jornadas AS (
        SELECT anterior.*,
          SUM(CASE WHEN chegada_anterior IS NULL OR TIMESTAMPDIFF(SECOND,chegada_anterior,data_hora_partida)>=129600 THEN 1 ELSE 0 END)
          OVER(PARTITION BY cpf_funcionario ORDER BY data_hora_partida,id_voo ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS bloco
        FROM anterior
    ) SELECT COUNT(*) INTO v_invalidos FROM (
        SELECT cpf_funcionario,bloco FROM jornadas GROUP BY cpf_funcionario,bloco
        -- Compara a primeira partida à última chegada do bloco, incluindo as pausas.
        -- Mais de 43200 s (12 h) é inválido; exatamente 12 h é aceito.
        HAVING TIMESTAMPDIFF(SECOND,MIN(data_hora_partida),MAX(data_hora_chegada))>43200
    ) invalidas;
    IF v_invalidos>0 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Jornada superior a 12 horas sem descanso de pelo menos 36 horas.'; END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_cadastrar_cliente
-- Cria, em uma transação, a conta USUARIO e o respectivo CLIENTE Ativo.
-- Recebe e-mail, nome, hash da senha, CPF e telefone; não recebe p_ator porque
-- é a operação de cadastro de uma nova conta. O hash deve ser produzido fora daqui.
-- Se uma inserção falhar, a outra também é desfeita.
-- ======================================================================
CREATE PROCEDURE sp_cadastrar_cliente(IN p_email VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_nome VARCHAR(120), IN p_hash VARCHAR(255), IN p_cpf CHAR(11), IN p_telefone VARCHAR(20))
SQL SECURITY DEFINER
principal: BEGIN
    
    
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        
        RESIGNAL;
    END;
    
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    -- Cria a conta e seu cadastro de cliente na mesma transação.
    INSERT INTO USUARIO VALUES(p_email,p_nome,p_hash,'Cliente');
    INSERT INTO CLIENTE VALUES(p_cpf,p_email,p_telefone,DATE(UTC_TIMESTAMP()-INTERVAL 3 HOUR),'Ativo');

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    
END$$

-- ======================================================================
-- PROCEDURE: sp_salvar_funcionario
-- Exige Gerente e cadastra ou atualiza o funcionário identificado pelo CPF.
-- Recebe ator, CPF, nome, cargo, salário e e-mail opcional de uma conta já existente.
-- O vínculo de conta, quando informado, exige perfil Gerente ou Administrador.
-- Não permite trocar o cargo de alguém já vinculado a alguma composição.
-- A rotina vincula uma conta interna, mas não cria essa conta.
-- ======================================================================
CREATE PROCEDURE sp_salvar_funcionario(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_cpf CHAR(11), IN p_nome VARCHAR(120), IN p_cargo VARCHAR(50), IN p_salario DECIMAL(10,2), IN p_email VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
SQL SECURITY DEFINER
principal: BEGIN
    
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Gerente');
    -- Se houver conta vinculada, confere se ela já existe e tem um perfil interno permitido.
    IF p_email IS NOT NULL AND NOT EXISTS(SELECT 1 FROM USUARIO WHERE email=p_email AND tipo_usuario IN('Gerente','Administrador')) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Funcionario so pode vincular conta de Gerente ou Administrador.';
    END IF;
    -- O CPF decide entre UPDATE do funcionário existente e INSERT de um novo registro.
    IF EXISTS(SELECT 1 FROM FUNCIONARIO WHERE cpf=p_cpf) THEN
        IF EXISTS(SELECT 1 FROM TRIPULACAO_FUNCIONARIO WHERE cpf_funcionario=p_cpf)
           AND EXISTS(SELECT 1 FROM FUNCIONARIO WHERE cpf=p_cpf AND cargo<>p_cargo) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Cargo vinculado a composicoes deve ser preservado; revise as composicoes antes.';
        END IF;
        UPDATE FUNCIONARIO SET nome=p_nome,cargo=p_cargo,salario=p_salario,email_usuario=p_email WHERE cpf=p_cpf;
    ELSE INSERT INTO FUNCIONARIO VALUES(p_cpf,p_nome,p_cargo,p_salario,p_email); END IF;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_salvar_trajeto
-- Exige Gerente e cria ou altera um trajeto.
-- Recebe ator, p_id INOUT, origem, destino e horários previstos.
-- p_id NULL cria o trajeto e devolve seu código; preenchido identifica uma alteração.
-- Só altera um trajeto existente que ainda não seja referenciado por nenhum voo,
-- incluindo voos cancelados, para preservar as informações históricas.
-- ======================================================================
CREATE PROCEDURE sp_salvar_trajeto(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, INOUT p_id INT, IN p_origem VARCHAR(100), IN p_destino VARCHAR(100), IN p_partida TIME, IN p_chegada TIME)
SQL SECURITY DEFINER
principal: BEGIN
    
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Gerente');
    -- p_id NULL sinaliza inclusão; um código preenchido sinaliza alteração.
    IF p_id IS NULL THEN
        INSERT INTO TRAJETO(local_embarque,local_chegada,horario_partida,horario_chegada) VALUES(p_origem,p_destino,p_partida,p_chegada);
        -- Devolve, pelo parâmetro INOUT, o identificador gerado nesta conexão.
        SET p_id=LAST_INSERT_ID();
    ELSE
        IF NOT EXISTS(SELECT 1 FROM TRAJETO WHERE codigo_trajeto=p_id) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Trajeto inexistente.'; END IF;
        IF EXISTS(SELECT 1 FROM VOO WHERE codigo_trajeto=p_id) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Trajeto utilizado: crie outro registro para preservar o historico.'; END IF;
        UPDATE TRAJETO SET local_embarque=p_origem,local_chegada=p_destino,horario_partida=p_partida,horario_chegada=p_chegada WHERE codigo_trajeto=p_id;
    END IF;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_salvar_aeronave
-- Exige Gerente e cadastra ou atualiza a aeronave identificada por p_id.
-- Recebe também modelo e capacidade. Em aeronave já usada por algum voo, não
-- permite alterar modelo ou capacidade; reenviar os mesmos valores é permitido.
-- Os CHECKs da tabela complementam a validação dos valores informados.
-- ======================================================================
CREATE PROCEDURE sp_salvar_aeronave(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_id VARCHAR(20), IN p_modelo VARCHAR(60), IN p_capacidade INT)
SQL SECURITY DEFINER
principal: BEGIN
    
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Gerente');
    -- Se a aeronave já existe, preserva a configuração quando houver qualquer voo vinculado.
    IF EXISTS(SELECT 1 FROM AERONAVE WHERE identificacao=p_id) THEN
        IF EXISTS(SELECT 1 FROM VOO WHERE identificacao_aeronave=p_id)
           AND EXISTS(SELECT 1 FROM AERONAVE WHERE identificacao=p_id AND (modelo<>p_modelo OR numero_assentos<>p_capacidade)) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Configuracao de aeronave utilizada deve ser preservada; troque o recurso do voo.';
        END IF;
        UPDATE AERONAVE SET modelo=p_modelo,numero_assentos=p_capacidade WHERE identificacao=p_id;
    ELSE INSERT INTO AERONAVE VALUES(p_id,p_modelo,p_capacidade); END IF;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_salvar_tripulacao
-- Exige Gerente e cria ou substitui a composição de uma equipe ainda não utilizada.
-- Recebe p_id INOUT e p_membros JSON, um array de objetos com cpf e funcao.
-- p_id NULL cria a equipe; preenchido substitui todos os seus vínculos atuais.
-- Ao final, valida quantidades e compatibilidade de funções. Se houver erro,
-- o rollback desfaz a criação ou restaura a composição anterior da equipe.
-- ======================================================================
CREATE PROCEDURE sp_salvar_tripulacao(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, INOUT p_id INT, IN p_membros JSON)
SQL SECURITY DEFINER
principal: BEGIN
    DECLARE v_invalidos INT;
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Gerente');
    -- Exige um array JSON com o número mínimo de integrantes antes de ler seus campos.
    IF p_membros IS NULL OR JSON_TYPE(p_membros)<>'ARRAY' OR JSON_LENGTH(p_membros)<4 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Informe uma lista com pelo menos quatro integrantes.'; END IF;
    -- JSON_TABLE transforma cada objeto do array em uma linha com cpf e funcao.
    -- ERROR ON EMPTY rejeita campo ausente; ERROR ON ERROR trata erros de extração
    -- ou conversão. A cláusula WHERE identifica valores nulos, CPFs ou funções inválidos.
    SELECT COUNT(*) INTO v_invalidos FROM JSON_TABLE(p_membros,'$[*]' COLUMNS(
      cpf VARCHAR(64) PATH '$.cpf' ERROR ON EMPTY ERROR ON ERROR,
      funcao VARCHAR(50) PATH '$.funcao' ERROR ON EMPTY ERROR ON ERROR
    )) jt WHERE cpf IS NULL OR NOT(cpf REGEXP '^[0-9]{11}$') OR funcao IS NULL OR funcao NOT IN('Piloto','Copiloto','Comissário');
    IF v_invalidos>0 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='CPF ou funcao invalida na composicao.'; END IF;
    IF p_id IS NULL THEN INSERT INTO TRIPULACAO VALUES(NULL); SET p_id=LAST_INSERT_ID();
    ELSE
        IF NOT EXISTS(SELECT 1 FROM TRIPULACAO WHERE id_tripulacao=p_id) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Tripulacao inexistente.'; END IF;
        IF EXISTS(SELECT 1 FROM VOO WHERE id_tripulacao=p_id) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Composicao utilizada: crie outra tripulacao.'; END IF;
        -- Em uma alteração permitida, remove a composição antiga para substituí-la integralmente.
        DELETE FROM TRIPULACAO_FUNCIONARIO WHERE id_tripulacao=p_id;
    END IF;
    -- Insere a lista completa; CPFs inexistentes ou repetidos encontram também as FKs e a PK.
    INSERT INTO TRIPULACAO_FUNCIONARIO
    SELECT p_id,cpf,funcao FROM JSON_TABLE(p_membros,'$[*]' COLUMNS(
      cpf VARCHAR(64) PATH '$.cpf' ERROR ON EMPTY ERROR ON ERROR,
      funcao VARCHAR(50) PATH '$.funcao' ERROR ON EMPTY ERROR ON ERROR
    )) jt;
    CALL _validar_composicao(p_id);

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_salvar_voo
-- Exige Administrador e cria ou altera um voo com recursos e horários definidos.
-- Recebe p_id INOUT, trajeto, aeronave, tripulação, partida, chegada e preço.
-- Na criação, o estado é Programado. Só altera voo Programado ainda não iniciado.
-- Depois de gravar provisoriamente, valida escala e ocupação antes do COMMIT.
-- Assim, a troca de aeronave deve comportar a ocupação e os assentos existentes.
-- Alterar preco_base não modifica os preços históricos já gravados em PASSAGEM.
-- ======================================================================
CREATE PROCEDURE sp_salvar_voo(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, INOUT p_id INT, IN p_trajeto INT, IN p_aeronave VARCHAR(20), IN p_tripulacao INT, IN p_partida DATETIME, IN p_chegada DATETIME, IN p_preco DECIMAL(10,2))
SQL SECURITY DEFINER
principal: BEGIN
    DECLARE v_status VARCHAR(15) DEFAULT NULL; DECLARE v_partida DATETIME;
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Administrador');
    IF p_partida IS NULL OR p_chegada IS NULL OR p_partida<=UTC_TIMESTAMP()-INTERVAL 3 HOUR OR p_chegada<=p_partida THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Partida deve ser futura e chegada deve ser posterior a partida.';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO VOO(codigo_trajeto,identificacao_aeronave,id_tripulacao,data_hora_partida,data_hora_chegada,status_voo,preco_base)
        VALUES(p_trajeto,p_aeronave,p_tripulacao,p_partida,p_chegada,'Programado',p_preco);
        SET p_id=LAST_INSERT_ID();
    ELSE
        -- Bloqueia a linha do voo existente até o fim da transação.
        -- As rotinas de compra que precisam de bloqueio incompatível aguardam essa linha.
        SELECT status_voo,data_hora_partida INTO v_status,v_partida FROM VOO WHERE id_voo=p_id FOR UPDATE;
        IF v_status IS NULL OR v_status<>'Programado' OR v_partida<=UTC_TIMESTAMP()-INTERVAL 3 HOUR THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Somente voo programado ainda nao iniciado pode ser alterado.';
        END IF;
        -- Atualiza fisicamente as reservas vencidas desse voo antes de validar a ocupação.
        UPDATE COMPRA SET status_compra='Cancelada' WHERE id_voo=p_id AND status_compra='Pendente'
          AND data_hora_compra<=UTC_TIMESTAMP()-INTERVAL 3 HOUR-INTERVAL 15 MINUTE;
        UPDATE VOO SET codigo_trajeto=p_trajeto,identificacao_aeronave=p_aeronave,id_tripulacao=p_tripulacao,
          data_hora_partida=p_partida,data_hora_chegada=p_chegada,preco_base=p_preco WHERE id_voo=p_id;
    END IF;
    -- Valida os dados provisoriamente gravados. Se houver conflito, o handler desfaz
    -- inclusive a alteração do voo e a limpeza de reservas feita nesta transação.
    CALL _validar_escala(p_id);
    CALL _validar_ocupacao(p_id);

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_cancelar_voo
-- Exige Administrador e cancela um voo Programado com partida ainda futura.
-- Recebe o ator e o ID do voo. Na mesma transação, compras Pendentes viram
-- Canceladas e compras Pagas viram Reembolsadas; depois o voo vira Cancelado.
-- Não apaga compras ou bilhetes. O reembolso é simulado pelo estado da compra.
-- ======================================================================
CREATE PROCEDURE sp_cancelar_voo(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_id INT)
SQL SECURITY DEFINER
principal: BEGIN
    DECLARE v_status VARCHAR(15) DEFAULT NULL; DECLARE v_partida DATETIME;
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Administrador');
    -- Bloqueia o voo e verifica seu estado e sua partida antes do cancelamento.
    SELECT status_voo,data_hora_partida INTO v_status,v_partida FROM VOO WHERE id_voo=p_id FOR UPDATE;
    IF v_status IS NULL OR v_status<>'Programado' OR v_partida<=UTC_TIMESTAMP()-INTERVAL 3 HOUR THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Voo inexistente, iniciado ou fora do estado Programado.'; END IF;
    -- CASE simula reembolso para Paga e cancelamento para Pendente, preservando outros estados.
    UPDATE COMPRA SET status_compra=CASE WHEN status_compra='Paga' THEN 'Reembolsada' ELSE 'Cancelada' END
      WHERE id_voo=p_id AND status_compra IN('Pendente','Paga');
    UPDATE VOO SET status_voo='Cancelado' WHERE id_voo=p_id;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_concluir_voo
-- Exige Administrador e conclui um voo Programado cuja chegada já foi alcançada.
-- Recebe o ator e o ID. Cancela reservas vencidas e muda o voo para Concluído.
-- Compras Pagas e seus bilhetes confirmados continuam preservados no histórico.
-- Uma chegada exatamente igual ao instante atual já satisfaz esta verificação.
-- ======================================================================
CREATE PROCEDURE sp_concluir_voo(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_id INT)
SQL SECURITY DEFINER
principal: BEGIN
    DECLARE v_status VARCHAR(15) DEFAULT NULL; DECLARE v_chegada DATETIME;
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Administrador');
    -- Bloqueia o voo e usa o horário de chegada para decidir se a conclusão é permitida.
    SELECT status_voo,data_hora_chegada INTO v_status,v_chegada FROM VOO WHERE id_voo=p_id FOR UPDATE;
    IF v_status IS NULL OR v_status<>'Programado' OR v_chegada>UTC_TIMESTAMP()-INTERVAL 3 HOUR THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Somente voo programado cuja chegada ja ocorreu pode ser concluido.'; END IF;
    UPDATE COMPRA SET status_compra='Cancelada' WHERE id_voo=p_id AND status_compra='Pendente'
      AND data_hora_compra<=UTC_TIMESTAMP()-INTERVAL 3 HOUR-INTERVAL 15 MINUTE;
    UPDATE VOO SET status_voo='Concluído' WHERE id_voo=p_id;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_excluir_recurso
-- Exige Gerente e exclui o recurso indicado por p_tipo e p_id.
-- Tipos aceitos, conforme os literais do código: Trajeto, Aeronave, Funcionario
-- e Tripulacao. O ID é texto para comportar código numérico, CPF ou identificação.
-- As FKs impedem remover recursos ainda referenciados; a equipe também possui
-- verificação explícita de uso. Um identificador inexistente pode remover zero
-- linhas sem erro, pois a rotina não verifica ROW_COUNT em todos os caminhos.
-- ======================================================================
CREATE PROCEDURE sp_excluir_recurso(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_tipo VARCHAR(20), IN p_id VARCHAR(64))
SQL SECURITY DEFINER
principal: BEGIN
    
    DECLARE v_lock INT DEFAULT 0;
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    -- Também libera o bloqueio nomeado da agenda, se ele foi obtido.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
        RESIGNAL;
    END;
    -- Coordena mudanças de agenda com um bloqueio nomeado desta base; espera até 10 s.
    -- Retorno 1 significa sucesso; 0 ou NULL fazem a rotina rejeitar a operação.
    -- GET_LOCK não é liberado por COMMIT/ROLLBACK, por isso há RELEASE_LOCK explícito.
    SET v_lock=GET_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40)),10);
    IF v_lock IS NULL OR v_lock<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Agenda ocupada; tente novamente.'; END IF;
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Gerente');
    -- Valida o formato dos IDs numéricos antes da conversão com CAST(... AS UNSIGNED).
    IF p_tipo IN('Trajeto','Tripulacao') AND (p_id IS NULL OR NOT(p_id REGEXP '^[0-9]+$')) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Identificador numerico invalido.'; END IF;
    IF p_tipo='Trajeto' THEN DELETE FROM TRAJETO WHERE codigo_trajeto=CAST(p_id AS UNSIGNED);
    ELSEIF p_tipo='Aeronave' THEN DELETE FROM AERONAVE WHERE identificacao=p_id;
    ELSEIF p_tipo='Funcionario' THEN DELETE FROM FUNCIONARIO WHERE cpf=p_id;
    ELSEIF p_tipo='Tripulacao' THEN
        IF EXISTS(SELECT 1 FROM VOO WHERE id_tripulacao=CAST(p_id AS UNSIGNED)) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Tripulacao utilizada nao pode ser excluida.'; END IF;
        -- Exclui primeiro os vínculos da equipe não utilizada e depois a própria equipe.
        DELETE FROM TRIPULACAO_FUNCIONARIO WHERE id_tripulacao=CAST(p_id AS UNSIGNED);
        DELETE FROM TRIPULACAO WHERE id_tripulacao=CAST(p_id AS UNSIGNED);
    ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Tipo de recurso invalido.'; END IF;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    IF v_lock=1 THEN DO RELEASE_LOCK(CONCAT('decolae:agenda:',LEFT(DATABASE(),40))); END IF;
END$$

-- ======================================================================
-- PROCEDURE: sp_criar_compra
-- Exige perfil Cliente e cadastro de cliente Ativo. Cria uma reserva Pendente.
-- Recebe ator, voo, forma de pagamento e p_itens JSON com passageiros e assentos.
-- Cada item contém cpf, nome, data_nascimento e numero_assento.
-- Devolve o código da compra por OUT p_codigo após uma chamada bem-sucedida.
-- Bloqueia o voo, valida os itens, registra passageiros e cria os bilhetes com
-- o preço capturado no início. Valida a ocupação antes de confirmar tudo junto.
-- Uma falha desfaz a compra, seus bilhetes e os passageiros novos desta transação.
-- ======================================================================
CREATE PROCEDURE sp_criar_compra(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_voo INT, IN p_forma VARCHAR(20), IN p_itens JSON, OUT p_codigo INT)
SQL SECURITY DEFINER
principal: BEGIN
    DECLARE v_cliente CHAR(11); DECLARE v_status VARCHAR(15) DEFAULT NULL;
    DECLARE v_partida DATETIME; DECLARE v_agora DATETIME; DECLARE v_preco DECIMAL(10,2); DECLARE v_invalidos INT;
    
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        
        RESIGNAL;
    END;
    
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Cliente');
    -- Identifica o comprador pelo e-mail e exige cadastro de cliente Ativo.
    SELECT MAX(cpf) INTO v_cliente FROM CLIENTE WHERE email_usuario=p_ator AND status_cliente='Ativo';
    IF v_cliente IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Cliente inexistente ou sem perfil ativo.'; END IF;
    IF p_itens IS NULL OR JSON_TYPE(p_itens)<>'ARRAY' OR JSON_LENGTH(p_itens)<1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Compra exige uma lista com pelo menos uma passagem.'; END IF;
    -- Bloqueia primeiro a linha do voo: compras concorrentes que seguem este fluxo
    -- aguardam sua vez e, depois, validam a situação atualizada dos assentos.
    -- O preço é capturado aqui para ser copiado para os novos bilhetes.
    SELECT status_voo,data_hora_partida,preco_base INTO v_status,v_partida,v_preco FROM VOO WHERE id_voo=p_voo FOR UPDATE;
    -- Captura o instante depois de obter o bloqueio, pois a operação pode ter esperado.
    SET v_agora=UTC_TIMESTAMP()-INTERVAL 3 HOUR;
    IF v_status IS NULL OR v_status<>'Programado' OR v_partida<=v_agora THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Voo indisponivel para venda.'; END IF;
    UPDATE COMPRA SET status_compra='Cancelada' WHERE id_voo=p_voo AND status_compra='Pendente' AND data_hora_compra<=v_agora-INTERVAL 15 MINUTE;
    -- Extrai os itens e verifica CPF, nome, nascimento e representação do assento.
    -- STR_TO_DATE converte nascimento no formato ano-mês-dia; datas futuras são rejeitadas.
    -- A capacidade e o assento já ocupado serão conferidos por _validar_ocupacao.
    SELECT COUNT(*) INTO v_invalidos FROM JSON_TABLE(p_itens,'$[*]' COLUMNS(
       cpf VARCHAR(64) PATH '$.cpf' ERROR ON EMPTY ERROR ON ERROR,
       nome VARCHAR(1000) PATH '$.nome' ERROR ON EMPTY ERROR ON ERROR,
       nascimento VARCHAR(64) PATH '$.data_nascimento' ERROR ON EMPTY ERROR ON ERROR,
       assento VARCHAR(64) PATH '$.numero_assento' ERROR ON EMPTY ERROR ON ERROR
    )) jt WHERE cpf IS NULL OR NOT(cpf REGEXP '^[0-9]{11}$') OR nome IS NULL OR CHAR_LENGTH(TRIM(nome))=0 OR CHAR_LENGTH(nome)>120
       OR nascimento IS NULL OR NOT(nascimento REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
       OR STR_TO_DATE(nascimento,'%Y-%m-%d') IS NULL OR STR_TO_DATE(nascimento,'%Y-%m-%d')>DATE(v_agora)
       OR assento IS NULL OR NOT(assento REGEXP '^[1-9][0-9]*$');
    IF v_invalidos>0 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Dados de passageiro ou assento invalidos.'; END IF;
    -- Cria a reserva Pendente; o código gerado será usado nos vínculos e nos bilhetes.
    INSERT INTO COMPRA(cpf_cliente,id_voo,data_hora_compra,forma_de_pagamento,status_compra) VALUES(v_cliente,p_voo,v_agora,p_forma,'Pendente');
    SET p_codigo=LAST_INSERT_ID();
    BEGIN
        DECLARE v_fim BOOL DEFAULT FALSE; DECLARE v_pos INT;
        DECLARE v_cpf CHAR(11); DECLARE v_nome VARCHAR(120); DECLARE v_nascimento DATE; DECLARE v_assento BIGINT;
        DECLARE v_nome_atual VARCHAR(120); DECLARE v_data_atual DATE;
        -- O cursor percorre os itens um a um. FOR ORDINALITY numera a posição original
        -- no array, iniciando em 1; ORDER BY cpf,pos organiza a ordem de processamento
        -- e de bloqueio dos passageiros, preservando a posição para o código do bilhete.
        DECLARE itens CURSOR FOR SELECT pos,cpf,nome,STR_TO_DATE(nascimento,'%Y-%m-%d'),CAST(assento AS UNSIGNED)
          FROM JSON_TABLE(p_itens,'$[*]' COLUMNS(
            pos FOR ORDINALITY,cpf VARCHAR(64) PATH '$.cpf',nome VARCHAR(1000) PATH '$.nome',
            nascimento VARCHAR(64) PATH '$.data_nascimento',assento VARCHAR(64) PATH '$.numero_assento'
          )) jt ORDER BY cpf,pos;
        -- Ao terminar a busca das linhas do cursor, marca v_fim para encerrar o LOOP.
        DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_fim=TRUE;
        OPEN itens;
        repetir: LOOP
            FETCH itens INTO v_pos,v_cpf,v_nome,v_nascimento,v_assento;
            IF v_fim THEN LEAVE repetir; END IF;
            -- Insere passageiro novo. Se o CPF já existir, a atribuição do próprio CPF
            -- mantém os dados anteriores; ela não sobrescreve nome ou nascimento.
            INSERT INTO PASSAGEIRO VALUES(v_cpf,v_nome,v_nascimento) ON DUPLICATE KEY UPDATE cpf=PASSAGEIRO.cpf;
            -- Bloqueia e lê o passageiro para comparar os dados recebidos com os já cadastrados.
            SELECT nome,data_nascimento INTO v_nome_atual,v_data_atual FROM PASSAGEIRO WHERE cpf=v_cpf FOR UPDATE;
            -- BINARY exige correspondência exata do nome, inclusive maiúsculas e acentos.
            IF BINARY v_nome_atual<>BINARY v_nome OR v_data_atual<>v_nascimento THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='CPF de passageiro ja cadastrado com dados diferentes.'; END IF;
            -- Gera um bilhete como B12-1 e grava o preço histórico capturado no voo.
            INSERT INTO PASSAGEM VALUES(CONCAT('B',p_codigo,'-',v_pos),p_codigo,v_cpf,v_assento,v_preco);
        END LOOP;
        CLOSE itens;
    END;
    -- Rejeita capacidade excedida, assento fora da aeronave ou duplicado antes do COMMIT.
    CALL _validar_ocupacao(p_voo);

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    
END$$

-- ======================================================================
-- PROCEDURE: sp_confirmar_compra
-- Exige perfil Cliente e comprova que a compra pertence ao ator informado.
-- Recebe ator e código da compra. Só confirma uma Pendente ainda dentro dos
-- 15 minutos, para um voo Programado com partida futura. No limite, rejeita.
-- Atualiza para Paga e valida novamente a ocupação, sem recalcular os preços.
-- Não repete a exigência de cliente Ativo feita em sp_criar_compra.
-- Não integra um serviço de pagamento real; simula a confirmação pelo estado.
-- ======================================================================
CREATE PROCEDURE sp_confirmar_compra(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_codigo INT)
SQL SECURITY DEFINER
principal: BEGIN
    
    DECLARE v_voo INT; DECLARE v_status_voo VARCHAR(15); DECLARE v_partida DATETIME;
    DECLARE v_estado VARCHAR(15); DECLARE v_cliente CHAR(11); DECLARE v_criada DATETIME; DECLARE v_agora DATETIME;
    
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        
        RESIGNAL;
    END;
    
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Cliente');
    SELECT MAX(id_voo) INTO v_voo FROM COMPRA WHERE codigo_compra=p_codigo;
    IF v_voo IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Compra inexistente.'; END IF;
    -- Mantém a ordem de bloqueio: primeiro o VOO, depois a COMPRA.
    SELECT status_voo,data_hora_partida INTO v_status_voo,v_partida FROM VOO WHERE id_voo=v_voo FOR UPDATE;
    SELECT status_compra,cpf_cliente,data_hora_compra INTO v_estado,v_cliente,v_criada FROM COMPRA WHERE codigo_compra=p_codigo FOR UPDATE;
    -- Confere a propriedade: o CPF comprador deve estar vinculado ao e-mail do ator.
    IF NOT EXISTS(SELECT 1 FROM CLIENTE WHERE cpf=v_cliente AND email_usuario=p_ator) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Compra pertence a outro cliente.'; END IF;
    SET v_agora=UTC_TIMESTAMP()-INTERVAL 3 HOUR;

    IF v_estado<>'Pendente' THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Compra nao esta pendente.'; END IF;
    -- No limite exato de 15 minutos, a reserva já venceu e a confirmação é rejeitada.
    -- Esse erro não atualiza fisicamente a compra; o estado efetivo vem da view.
    IF v_criada+INTERVAL 15 MINUTE<=v_agora THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Reserva vencida.'; END IF;
    IF v_status_voo<>'Programado' OR v_partida<=v_agora THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Voo indisponivel para confirmacao.'; END IF;
    -- A mudança para Paga faz os bilhetes aparecerem Confirmados em vw_passagem.
    UPDATE COMPRA SET status_compra='Paga' WHERE codigo_compra=p_codigo;
    CALL _validar_ocupacao(v_voo);

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    
END$$

-- ======================================================================
-- PROCEDURE: sp_cancelar_compra
-- Exige perfil Cliente e propriedade da compra indicada por p_codigo.
-- Cancela a compra inteira, sem opção para selecionar somente um bilhete.
-- Antes da partida: Pendente vira Cancelada e Paga vira Reembolsada.
-- Se já estiver Cancelada ou Reembolsada, a rotina não altera novamente o estado.
-- Os bilhetes permanecem no histórico e deixam de ocupar assento pela view.
-- Também não repete a verificação de cliente Ativo feita na criação.
-- ======================================================================
CREATE PROCEDURE sp_cancelar_compra(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, IN p_codigo INT)
SQL SECURITY DEFINER
principal: BEGIN
    
    DECLARE v_voo INT; DECLARE v_status_voo VARCHAR(15); DECLARE v_partida DATETIME;
    DECLARE v_estado VARCHAR(15); DECLARE v_cliente CHAR(11); DECLARE v_criada DATETIME; DECLARE v_agora DATETIME;
    
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        
        RESIGNAL;
    END;
    
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Cliente');
    SELECT MAX(id_voo) INTO v_voo FROM COMPRA WHERE codigo_compra=p_codigo;
    IF v_voo IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Compra inexistente.'; END IF;
    -- Mantém a ordem de bloqueio: primeiro o VOO, depois a COMPRA.
    SELECT status_voo,data_hora_partida INTO v_status_voo,v_partida FROM VOO WHERE id_voo=v_voo FOR UPDATE;
    SELECT status_compra,cpf_cliente,data_hora_compra INTO v_estado,v_cliente,v_criada FROM COMPRA WHERE codigo_compra=p_codigo FOR UPDATE;
    -- Confere a propriedade: o CPF comprador deve estar vinculado ao e-mail do ator.
    IF NOT EXISTS(SELECT 1 FROM CLIENTE WHERE cpf=v_cliente AND email_usuario=p_ator) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Compra pertence a outro cliente.'; END IF;
    SET v_agora=UTC_TIMESTAMP()-INTERVAL 3 HOUR;

    -- Somente compras ainda Pendentes ou Pagas entram na mudança de estado e no teste de partida.
    IF v_estado IN('Pendente','Paga') THEN
        IF v_partida<=v_agora THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Cancelamento pelo cliente somente antes da partida.'; END IF;
        UPDATE COMPRA SET status_compra=CASE WHEN v_estado='Paga' THEN 'Reembolsada' ELSE 'Cancelada' END WHERE codigo_compra=p_codigo;
    END IF;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    
END$$

-- ======================================================================
-- PROCEDURE: sp_expirar_reservas
-- Exige Administrador e atualiza fisicamente as reservas Pendentes vencidas.
-- Percorre os voos com reservas de 15 minutos ou mais e muda essas compras para
-- Canceladas. Todo o percurso é confirmado por um único COMMIT ao final.
-- As views já desconsideram reservas vencidas antes dessa atualização física.
-- Criar a procedure não a agenda: alguém precisa chamá-la para executar a limpeza.
-- ======================================================================
CREATE PROCEDURE sp_expirar_reservas(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
SQL SECURITY DEFINER
principal: BEGIN
    DECLARE v_fim BOOL DEFAULT FALSE; DECLARE v_voo INT; DECLARE v_lock_voo INT;
    -- DISTINCT evita repetir voos; ORDER BY mantém uma ordem estável de bloqueio.
    DECLARE voos CURSOR FOR SELECT DISTINCT id_voo FROM COMPRA WHERE status_compra='Pendente'
      AND data_hora_compra<=UTC_TIMESTAMP()-INTERVAL 3 HOUR-INTERVAL 15 MINUTE ORDER BY id_voo;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_fim=TRUE;
    
    -- Em erro SQL, desfaz a transação e repassa o erro original.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        
        RESIGNAL;
    END;
    
    -- Inicia a transação no isolamento READ COMMITTED: leituras comuns veem dados
    -- confirmados. A coordenação de disputas utiliza também os bloqueios explícitos.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    
    CALL _exigir_perfil(p_ator,'Administrador');
    OPEN voos;
    repetir: LOOP
        FETCH voos INTO v_voo;
        IF v_fim THEN LEAVE repetir; END IF;
        -- Bloqueia o voo antes de atualizar suas reservas, seguindo o padrão das compras.
        SELECT id_voo INTO v_lock_voo FROM VOO WHERE id_voo=v_voo FOR UPDATE;
        UPDATE COMPRA SET status_compra='Cancelada' WHERE id_voo=v_voo AND status_compra='Pendente'
          AND data_hora_compra<=UTC_TIMESTAMP()-INTERVAL 3 HOUR-INTERVAL 15 MINUTE;
    END LOOP;
    CLOSE voos;

    -- Confirma todas as alterações desta operação quando nenhuma validação falhou.
    COMMIT;
    
END$$


-- Leitura autenticada: a aplicação fornece o e-mail extraído de sua sessão.
-- ======================================================================
-- PROCEDURE: sp_listar_voos
-- Consulta pública da API do projeto, mas exige uma conta de aplicação existente.
-- Recebe p_ator; aceita Cliente, Gerente ou Administrador.
-- Retorna voos Programados, futuros e com assentos disponíveis, em ordem de partida.
-- Não recebe filtros de origem, destino ou data nesta versão.
-- A disponibilidade é uma consulta momentânea; sp_criar_compra a valida novamente.
-- ======================================================================
CREATE PROCEDURE sp_listar_voos(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci) SQL SECURITY DEFINER
BEGIN
    -- NULL no segundo parâmetro exige somente a existência da conta.
    CALL _exigir_perfil(p_ator,NULL);
    SELECT * FROM vw_voo_disponibilidade WHERE status_voo='Programado'
      AND data_hora_partida>UTC_TIMESTAMP()-INTERVAL 3 HOUR AND assentos_disponiveis>0 ORDER BY data_hora_partida,id_voo;
END$$

-- ======================================================================
-- PROCEDURE: sp_listar_compras
-- Exige Cliente e lista somente as compras vinculadas ao e-mail do ator.
-- Usa vw_compra para devolver total, prazo e estado efetivo, inclusive vencimento.
-- Inclui compras dos diferentes estados e ordena das mais recentes para as antigas.
-- Não restringe o resultado apenas às compras que ainda ocupam lugar.
-- ======================================================================
CREATE PROCEDURE sp_listar_compras(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci) SQL SECURITY DEFINER
BEGIN
    CALL _exigir_perfil(p_ator,'Cliente');
    -- O JOIN e o filtro pelo e-mail limitam a consulta às compras do próprio cliente.
    SELECT c.* FROM vw_compra c JOIN CLIENTE cl ON cl.cpf=c.cpf_cliente
      WHERE cl.email_usuario=p_ator ORDER BY c.data_hora_compra DESC,c.codigo_compra;
END$$

-- ======================================================================
-- PROCEDURE: sp_detalhar_compra
-- Exige Cliente, existência da compra e propriedade correspondente ao ator.
-- Recebe ator e código e devolve DOIS conjuntos de resultados:
-- 1) dados da compra na vw_compra; 2) bilhetes com nome e nascimento dos passageiros.
-- A aplicação deve consumir os dois resultados. Os bilhetes são ordenados por assento.
-- ======================================================================
CREATE PROCEDURE sp_detalhar_compra(IN p_ator VARCHAR(254) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,IN p_codigo INT) SQL SECURITY DEFINER
BEGIN
    CALL _exigir_perfil(p_ator,'Cliente');
    IF NOT EXISTS(SELECT 1 FROM COMPRA c JOIN CLIENTE cl ON cl.cpf=c.cpf_cliente WHERE c.codigo_compra=p_codigo AND cl.email_usuario=p_ator) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Compra inexistente ou pertencente a outro cliente.';
    END IF;
    -- Primeiro conjunto de resultados: cabeçalho da compra, total, prazo e estado efetivo.
    SELECT * FROM vw_compra WHERE codigo_compra=p_codigo;
    -- Segundo conjunto de resultados: bilhetes e dados dos passageiros daquela compra.
    SELECT p.*,ps.nome,ps.data_nascimento FROM vw_passagem p JOIN PASSAGEIRO ps ON ps.cpf=p.cpf_passageiro
      WHERE p.codigo_compra=p_codigo ORDER BY p.numero_assento;
END$$

-- Restaura o terminador habitual do cliente SQL depois de concluir as definições.
DELIMITER ;
