-- Configuração do lado do jogo (LOVE).
-- SALA precisa ser igual ao NodeMCU
return {
  -- Endereco e porta do servidor MQTT compartilhado pelo jogo e pelos controles.
  BROKER = "test.mosquitto.org",
  PORTA = 1883,
  SALA = "quiz-inf1350-2f76fa",
  -- Nome da rede do NodeMCU exibido aos jogadores na tela inicial
  REDE_CELULAR = "QUIZ", -- só para mostrar no lobby
}
