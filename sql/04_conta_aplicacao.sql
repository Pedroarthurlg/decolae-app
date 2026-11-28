-- DECOLAÊ — ARQUIVO 4: CONTA DA APLICAÇÃO
-- Requer 01_tabelas.sql, 02_views.sql e 03_procedures.sql.
-- Execute em uma conexão administrativa. Troque a senha antes de usar fora da demonstração.
--
-- Princípio do menor privilégio, como recomendado no cabeçalho de 03_procedures.sql:
--  * ESCRITA: somente pelas 16 procedures públicas (EXECUTE). As rotinas privadas
--    (_exigir_perfil, _validar_*) não recebem EXECUTE; as públicas as chamam com
--    os privilégios do definidor (SQL SECURITY DEFINER).
--  * LEITURA: SELECT nas tabelas e views, para o que as procedures não cobrem:
--    login (hash da senha), catálogos do gerente/administrador, mapa de assentos
--    e relatórios. Nenhum INSERT, UPDATE ou DELETE direto.

CREATE USER IF NOT EXISTS 'decolae_app'@'localhost' IDENTIFIED BY 'decolae_app_senha';
CREATE USER IF NOT EXISTS 'decolae_app'@'127.0.0.1' IDENTIFIED BY 'decolae_app_senha';

GRANT SELECT ON decolae.* TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';

GRANT EXECUTE ON PROCEDURE decolae.sp_cadastrar_cliente  TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_salvar_funcionario TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_salvar_trajeto     TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_salvar_aeronave    TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_salvar_tripulacao  TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_salvar_voo         TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_cancelar_voo       TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_concluir_voo       TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_excluir_recurso    TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_criar_compra       TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_confirmar_compra   TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_cancelar_compra    TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_expirar_reservas   TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_listar_voos        TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_listar_compras     TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
GRANT EXECUTE ON PROCEDURE decolae.sp_detalhar_compra    TO 'decolae_app'@'localhost', 'decolae_app'@'127.0.0.1';
