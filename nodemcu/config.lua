-- Configuração do NodeMCU (ponte entre os celulares e o jogo).
return {
  -- Rede com internet onde o NodeMCU se conecta para falar com o broker
  SSID   = "525C FIBRA",
  SENHA  = "Q7ctDDt$Ns",

  -- Rede que o próprio NodeMCU cria para os celulares dos jogadores
  AP_SSID  = "QUIZ",
  AP_SENHA = "quiz1234", -- mínimo 8 caracteres

  -- O broker e a sala devem coincidir com os valores usados pelo jogo
  BROKER = "test.mosquitto.org",
  PORTA  = 1883,
  SALA   = "quiz-inf1350-2f76fa", -- igual ao config.lua do jogo

  -- Pinos dos LEDs que indicam a conexao e o estado do jogo
  LED_VERDE = 7,
  LED_VERMELHO = 0,
}
