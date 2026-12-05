-- Aguarda tres segundos antes de iniciar para permitir interromper a inicializacao
-- Se precisar desativar a inicializacao automatica, remova init.lua durante a espera
print("Quiz: iniciando em 3 s...")
tmr.create():alarm(3000, tmr.ALARM_SINGLE, function()
  dofile("controle.lua")
end)
