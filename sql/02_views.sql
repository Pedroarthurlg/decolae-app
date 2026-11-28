-- DECOLAÊ — ARQUIVO 2/3: VIEWS
-- Requer a execução bem-sucedida de 01_tabelas.sql.
-- Cria vw_compra, vw_passagem e vw_voo_disponibilidade.
-- Ordem de execução: 01_tabelas.sql -> 02_views.sql -> 03_procedures.sql.

-- Repete as configurações para permitir a execução em outra conexão.
SET NAMES utf8mb4 COLLATE utf8mb4_0900_as_cs;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
SET SESSION time_zone = '-03:00';
USE decolae;

-- VIEWS: CONSULTAS REUTILIZÁVEIS
-- Estas views calculam informações a partir das tabelas quando são consultadas.
-- Não são cópias independentes dos resultados e não atualizam o estado gravado.
-- Por isso, uma reserva pode aparecer vencida antes da limpeza física da COMPRA.
-- ======================================================================
-- VIEW: vw_compra
-- Apresenta a compra com prazo de pagamento, total e estado efetivo.
-- O prazo é de 15 minutos a partir da criação; no instante exato do limite,
-- uma Pendente já aparece como Cancelada. O estado armazenado continua intacto.
-- O valor_total preserva os preços originais dos bilhetes, inclusive quando a
-- compra foi cancelada ou reembolsada; esse total não equivale à receita líquida.
-- ======================================================================
CREATE VIEW vw_compra AS
-- c é um alias de COMPRA; c.* traz todas as suas colunas armazenadas.
SELECT c.*,
       -- Acrescenta 15 minutos ao instante da criação para obter o prazo de pagamento.
       DATE_ADD(c.data_hora_compra, INTERVAL 15 MINUTE) AS data_hora_limite_pagamento,
       -- COALESCE substitui por zero um total ausente, como em uma compra sem bilhetes.
       COALESCE(t.valor_total, 0) AS valor_total,
       -- CASE calcula o estado apresentado sem executar UPDATE na tabela.
       CASE WHEN c.status_compra = 'Pendente'
                  AND DATE_ADD(c.data_hora_compra, INTERVAL 15 MINUTE) <= UTC_TIMESTAMP() - INTERVAL 3 HOUR
            THEN 'Cancelada' ELSE c.status_compra END AS status_compra_efetivo
FROM COMPRA c
-- A subconsulta agrupa os bilhetes por compra e soma seus preços.
-- LEFT JOIN mantém a compra no resultado mesmo quando não há soma correspondente.
LEFT JOIN (SELECT codigo_compra, SUM(preco) AS valor_total FROM PASSAGEM GROUP BY codigo_compra) t
       ON t.codigo_compra = c.codigo_compra;

-- ======================================================================
-- VIEW: vw_passagem
-- Enriquece o bilhete com voo, comprador, estado calculado e ocupa_assento.
-- Compra Paga -> Confirmada; Pendente com menos de 15 minutos -> Reservada;
-- demais situações -> Cancelada. No limite de 15 minutos, a reserva perde validade.
-- ocupa_assento é uma expressão lógica, usada para contar apenas bilhetes ativos.
-- Uma passagem de compra Paga continua Confirmada no histórico após o voo.
-- ======================================================================
CREATE VIEW vw_passagem AS
SELECT p.*, c.id_voo, c.cpf_cliente,
       CASE WHEN c.status_compra = 'Paga' THEN 'Confirmada'
            WHEN c.status_compra = 'Pendente'
                 AND c.data_hora_compra > UTC_TIMESTAMP() - INTERVAL 3 HOUR - INTERVAL 15 MINUTE
                 THEN 'Reservada'
            ELSE 'Cancelada' END AS status_passagem,
       -- A expressão retorna verdadeiro para compra Paga ou Pendente ainda válida.
       -- WHERE ocupa_assento, usado nas validações, seleciona somente essas linhas.
       (c.status_compra = 'Paga' OR
        (c.status_compra = 'Pendente' AND c.data_hora_compra > UTC_TIMESTAMP() - INTERVAL 3 HOUR - INTERVAL 15 MINUTE)) AS ocupa_assento
-- O JOIN obtém o voo e o comprador por meio do vínculo entre passagem e compra.
FROM PASSAGEM p JOIN COMPRA c ON c.codigo_compra = p.codigo_compra;

-- ======================================================================
-- VIEW: vw_voo_disponibilidade
-- Reúne os dados do voo, trajeto e aeronave e calcula a disponibilidade.
-- Disponíveis = capacidade - bilhetes confirmados - reservas válidas.
-- Apesar do nome quantidade_passageiros, a contagem é de bilhetes confirmados,
-- não de CPFs distintos. Esta view não filtra voos futuros nem apenas Programados;
-- esse filtro é feito por sp_listar_voos.
-- ======================================================================
CREATE VIEW vw_voo_disponibilidade AS
-- DATE extrai apenas a data da partida; v.* mantém os demais campos do voo.
SELECT v.*, DATE(v.data_hora_partida) AS data_voo,
       t.local_embarque, t.local_chegada, a.modelo, a.numero_assentos,
       COALESCE(q.confirmados, 0) AS quantidade_passageiros,
       COALESCE(q.reservados, 0) AS reservas_validas,
       a.numero_assentos - COALESCE(q.confirmados, 0) - COALESCE(q.reservados, 0) AS assentos_disponiveis
FROM VOO v JOIN TRAJETO t ON t.codigo_trajeto = v.codigo_trajeto
JOIN AERONAVE a ON a.identificacao = v.identificacao_aeronave
-- Mantém também os voos sem bilhetes; COALESCE transforma suas contagens em zero.
LEFT JOIN (
    SELECT c.id_voo,
           -- No MySQL, verdadeiro contribui com 1 e falso com 0 para estas somas.
           -- Como o JOIN abaixo produz uma linha por passagem, as somas contam bilhetes.
           SUM(c.status_compra = 'Paga') AS confirmados,
           SUM(c.status_compra = 'Pendente' AND c.data_hora_compra > UTC_TIMESTAMP() - INTERVAL 3 HOUR - INTERVAL 15 MINUTE) AS reservados
    FROM COMPRA c JOIN PASSAGEM p ON p.codigo_compra = c.codigo_compra
    GROUP BY c.id_voo
) q ON q.id_voo = v.id_voo;

