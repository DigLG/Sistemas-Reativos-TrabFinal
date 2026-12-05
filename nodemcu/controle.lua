-- NodeMCU como ponte: cria uma rede Wi-Fi para os celulares, serve a página
-- de controle (pagina.html) e repassa entradas e respostas ao jogo via MQTT.
--
-- Rotas HTTP (http://192.168.4.1):
--   / -> página de controle
--   /join?n=NOME&i=ID -> entra na sala ("ok" | "usado" | "erro")
--   /resp?n=NOME&o=1..4 -> responde ("ok")
--   /st?n=NOME -> "estado|pergunta|resultado|opcaoEnviada"
--
-- LEDs: vermelho piscando = sem broker; verde piscando = pergunta aberta;
-- verde fixo = conectado, fora de pergunta.

local cfg = dofile("config.lua")
local P = "quiz/" .. cfg.SALA .. "/"

local cli = mqtt.Client("ponte-" .. node.chipid(), 60)
local conectado, conectando = false, false

local estado = "off" -- off | lobby | pergunta | resultado | placar | fim
local num = 0
local donos = {} -- nome -> id do celular (evita dois celulares com o mesmo nome)
local enviadas = {} -- nome -> opção enviada na pergunta atual
local res = {} -- nome -> "certo 850" | "errado"

------------------------------------------------------------------------
-- LEDs
------------------------------------------------------------------------

gpio.mode(cfg.LED_VERDE, gpio.OUTPUT)
gpio.mode(cfg.LED_VERMELHO, gpio.OUTPUT)
local pisca = tmr.create()
local aceso = false

local function fixo(verde, vermelho)
  -- Para de piscar antes de definir os LEDs em um estado constante
  pisca:stop()
  gpio.write(cfg.LED_VERDE, verde)
  gpio.write(cfg.LED_VERMELHO, vermelho)
end

local function piscar(pino, ms)
  -- Alterna o LED escolhido para sinalizar uma atividade ou falha
  fixo(gpio.LOW, gpio.LOW)
  aceso = false
  pisca:alarm(ms, tmr.ALARM_AUTO, function()
    aceso = not aceso
    gpio.write(pino, aceso and gpio.HIGH or gpio.LOW)
  end)
end

------------------------------------------------------------------------
-- MQTT
------------------------------------------------------------------------

local function publicar(sub, msg)
  if conectado then cli:publish(P .. sub, msg, 0, 0) end
end

local function reentrarTodos()
  for nome in pairs(donos) do publicar("join", nome) end
end

cli:on("message", function(c, topico, dado)
  if not dado then return end
  -- Atualiza o estado local conforme as mensagens publicadas pelo jogo
  if topico == P .. "estado" then
    local tipo, n = dado:match("^(%S+)%s*(%d*)")
    if not tipo then return end
    if tipo == "pergunta" then
      num = tonumber(n) or num
      enviadas, res = {}, {}
      piscar(cfg.LED_VERDE, 150)
    else
      if tipo == "lobby" then
        enviadas, res = {}, {}
        reentrarTodos() -- jogo (re)iniciado: reapresenta quem já está aqui
      end
      fixo(gpio.HIGH, gpio.LOW)
    end
    estado = tipo
  elseif topico:sub(1, #P + 4) == P .. "res/" then
    local nome = topico:sub(#P + 5)
    if dado ~= "ok" then res[nome] = dado end
  end
end)

local conectar

local function tentarDeNovo()
  -- Evita tentativas em sequencia muito rapida quando o broker esta indisponivel
  tmr.create():alarm(3000, tmr.ALARM_SINGLE, conectar)
end

cli:on("offline", function()
  print("MQTT offline")
  conectado = false
  estado = "off"
  piscar(cfg.LED_VERMELHO, 300)
  tentarDeNovo()
end)

function conectar()
  if conectado or conectando then return end
  conectando = true
  cli:connect(cfg.BROKER, cfg.PORTA, false,
    function(c)
      conectando, conectado = false, true
      estado = "lobby"
      print("MQTT conectado")
      fixo(gpio.HIGH, gpio.LOW)
      c:subscribe({ [P .. "estado"] = 0, [P .. "res/#"] = 0 }, reentrarTodos)
    end,
    function(c, motivo)
      conectando = false
      print("MQTT falhou: " .. tostring(motivo))
      tentarDeNovo()
    end)
end

------------------------------------------------------------------------
-- HTTP
------------------------------------------------------------------------

local function limpa(s)
  -- Mantem nomes e identificadores simples para uso em topicos e URLs
  s = (s or ""):gsub("[^%w]", "")
  return s:sub(1, 10)
end

local function param(q, chave)
  -- Busca o valor de um parametro em uma query string HTTP
  return q:match("[?&]" .. chave .. "=([^&]*)")
end

local function responder(sck, corpo)
  -- Envia uma resposta curta e fecha a conexao depois da transmissao
  sck:on("sent", function(s) s:close() end)
  sck:send("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n"
    .. "Connection: close\r\n\r\n" .. corpo)
end

local function enviarPagina(sck)
  -- Transmite a pagina em blocos para evitar carregar o arquivo inteiro na memoria
  local f = file.open("pagina.html", "r")
  if not f then return responder(sck, "pagina.html nao encontrada") end
  sck:on("sent", function(s)
    local bloco = f:read(512)
    if bloco then
      s:send(bloco)
    else
      f:close()
      s:close()
    end
  end)
  sck:send("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n")
end

local function tratar(sck, req)
  -- Direciona cada rota para a acao correspondente do controle
  local alvo = req:match("^GET (%S+)")
  if not alvo then return sck:close() end
  local caminho = alvo:match("^[^?]*")
  local q = alvo:match("%?.*$") or ""
  local nome = limpa(param(q, "n"))

  if caminho == "/" then
    enviarPagina(sck)

  elseif caminho == "/st" then
    -- O celular consulta este estado periodicamente para atualizar a interface
    responder(sck, estado .. "|" .. num .. "|" .. (res[nome] or "") .. "|" .. (enviadas[nome] or 0))

  elseif caminho == "/join" then
    local id = limpa(param(q, "i"))
    if nome == "" or id == "" then
      responder(sck, "erro")
    elseif donos[nome] and donos[nome] ~= id then
      responder(sck, "usado")
    else
      donos[nome] = id
      publicar("join", nome)
      responder(sck, "ok")
    end

  elseif caminho == "/resp" then
    local o = tonumber(param(q, "o"))
    -- Registra somente a primeira opcao valida enviada durante as perguntas
    if estado == "pergunta" and donos[nome] and not enviadas[nome] and o and o >= 1 and o <= 4 then
      enviadas[nome] = o
      publicar("resp", nome .. " " .. o)
    end
    responder(sck, "ok")

  else
    responder(sck, "?")
  end
end

local srv = net.createServer(net.TCP, 10)
srv:listen(80, function(conn)
  -- Processa o primeiro bloco recebido de cada requisicao
  local feito = false
  conn:on("receive", function(sck, req)
    if feito then return end -- só a primeira parte do pedido interessa
    feito = true
    tratar(sck, req)
  end)
end)

------------------------------------------------------------------------
-- Wi-Fi: ponto de acesso para os celulares + estação para a internet
------------------------------------------------------------------------

piscar(cfg.LED_VERMELHO, 300)

wifi.setmode(wifi.STATIONAP)
wifi.ap.config({ ssid = cfg.AP_SSID, pwd = cfg.AP_SENHA, max = 4 })
wifi.eventmon.register(wifi.eventmon.STA_GOT_IP, function(t)
  print("Internet ok, IP " .. t.IP)
  conectar()
end)
wifi.sta.config({ ssid = cfg.SSID, pwd = cfg.SENHA, auto = true })
print("Rede dos jogadores: " .. cfg.AP_SSID .. "  ->  http://192.168.4.1")
