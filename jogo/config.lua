-- Configuração do lado do jogo (LOVE).
-- SALA precisa ser igual ao NodeMCU
return {
  -- Endereco e porta do servidor MQTT compartilhado pelo jogo e pelos controles.
  BROKER = "terrasim.inf.puc-rio.br",
  PORTA = 1883,
  SALA = "quiz-minha-sala-123",
  -- Nome da rede do NodeMCU exibido aos jogadores na tela inicial
  REDE_CELULAR = "QUIZ", -- só para mostrar no lobby
}
