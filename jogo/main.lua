-- Alunos:
-- Diego Gomes - 2321299
-- Guilherme Senko - 2011478
-- Robert Ronald - 2020336
--
-- Quiz minigame
--
-- Tópicos (prefixo quiz/<SALA>/):
--   jogo -> nós : estado  "lobby" | "pergunta <n>" | "resultado" | "placar" | "fim"
--   jogo -> nó : res/<NOME> "ok" | "certo <pontos>" | "errado"
--   nó -> jogo : join "<NOME>"
--   nó -> jogo : resp "<NOME> <opcao 1-4>"
--
-- Teclas: ESPAÇO avança | T adiciona/remove o jogador de teclado | 1-4 responde por ele | ESC sai

local cfg = require("config")
local bancoPerguntas = require("perguntas")
-- LuaSocket do LOVE 11 nao cria a variavel global "socket"; a mqtt_library depende dela
socket = require("socket")
local MQTT = require("mqtt_library")

local W, H = 1280, 720
local QUANTIDADE_PERGUNTAS = 10
local perguntas = {}
local P = "quiz/" .. cfg.SALA .. "/"
local TECLADO = "TECLADO"

local CORES = {
  { 0.89, 0.11, 0.24 }, -- 1 vermelho
  { 0.13, 0.42, 0.82 }, -- 2 azul
  { 0.84, 0.60, 0.03 }, -- 3 amarelo
  { 0.16, 0.55, 0.10 }, -- 4 verde
}

local fontes = {}

-- rede
local cliente = nil
local statusRede = "desconectado"
local proximaTentativa = 0

-- jogo
local estado = "lobby" -- lobby | pergunta | resultado | placar | fim
local jogadores = {} -- nome -> { nome, pontos, resposta, tempo, ganho, sequencia }
local ordem = {} -- nomes na ordem de entrada
local atual = 0
local inicioPergunta = 0
local contagem = { 0, 0, 0, 0 }

------------------------------------------------------------------------
-- Rede
------------------------------------------------------------------------

local function publicar(sub, msg)
  if not cliente then return end
  -- Para evitar o encerramento do jogo se a conexao MQTT falhar durante o envio
  local ok, err = pcall(cliente.publish, cliente, P .. sub, msg)
  if not ok then
    statusRede = "erro ao publicar: " .. tostring(err)
  end
end

local function avisarEstado()
  if estado == "pergunta" then
    publicar("estado", "pergunta " .. atual)
  else
    publicar("estado", estado)
  end
end

local function numJogadores() return #ordem end

local function entrar(nome)
  if not jogadores[nome] then
    jogadores[nome] = { nome = nome, pontos = 0, sequencia = 0, ganho = 0 }
    table.insert(ordem, nome)
  end
  publicar("res/" .. nome, "ok")
end

local function sair(nome)
  jogadores[nome] = nil
  for i, n in ipairs(ordem) do
    if n == nome then table.remove(ordem, i) break end
  end
end

local encerrarPergunta -- declarada adiante

local function todosResponderam()
  for _, nome in ipairs(ordem) do
    if not jogadores[nome].resposta then return false end
  end
  return #ordem > 0
end

local function responder(nome, opcao)
  if estado ~= "pergunta" then return end
  if opcao < 1 or opcao > 4 then return end
  local j = jogadores[nome]
  if not j then
    entrar(nome) -- entrou atrasado: aceita mesmo assim
    j = jogadores[nome]
  end
  if j.resposta then return end -- só vale a primeira resposta
  j.resposta = opcao
  -- O tempo de resposta determina a pontuacao recebida por um acerto
  j.tempo = love.timer.getTime() - inicioPergunta
  if todosResponderam() then encerrarPergunta() end
end

local function aoReceber(topico, msg)
  -- Converte as mensagens do controle em entradas ou respostas dos jogadores
  if topico == P .. "join" then
    local nome = msg:match("^(%S+)")
    if nome then entrar(nome) end
  elseif topico == P .. "resp" then
    local nome, op = msg:match("^(%S+)%s+(%d)")
    if nome then responder(nome, tonumber(op)) end
  end
end

local function conectar()
  -- Cria o cliente, assina os topicos de entrada e agenda nova tentativa em caso de falha
  local ok, err = pcall(function()
    local c = MQTT.client.create(cfg.BROKER, cfg.PORTA, aoReceber)
    local e = c:connect("love-quiz-" .. math.random(100000, 999999))
    if e then error(e) end
    c:subscribe({ P .. "join", P .. "resp" })
    cliente = c
  end)
  if ok then
    statusRede = "conectado a " .. cfg.BROKER
    avisarEstado() -- nós que já estavam ligados respondem com join
  else
    cliente = nil
    statusRede = "sem conexão (" .. tostring(err) .. ")"
    proximaTentativa = love.timer.getTime() + 3
  end
end

local function cuidarDaRede()
  -- Processa mensagens pendentes e tenta reconectar quando o broker fica indisponivel
  if cliente then
    local ok, e = pcall(cliente.handler, cliente)
    if not ok or e then
      statusRede = "conexão perdida (" .. tostring(e) .. ")"
      cliente = nil
      proximaTentativa = love.timer.getTime() + 3
    end
  elseif love.timer.getTime() >= proximaTentativa then
    conectar()
  end
end

------------------------------------------------------------------------
-- Lógica do jogo
------------------------------------------------------------------------

local function iniciarPergunta()
  atual = atual + 1
  -- Limpa as respostas anteriores antes de abrir a nova pergunta
  for _, nome in ipairs(ordem) do
    local j = jogadores[nome]
    j.resposta, j.tempo, j.ganho = nil, nil, 0
  end
  estado = "pergunta"
  inicioPergunta = love.timer.getTime()
  avisarEstado()
end

local function sortearPerguntas()
  local indices = {}
  for i = 1, #bancoPerguntas do
    indices[i] = i
  end

  -- Embaralha os indices sem alterar a ordem do banco de perguntas.
  for i = #indices, 2, -1 do
    local j = math.random(i)
    indices[i], indices[j] = indices[j], indices[i]
  end

  perguntas = {}
  local quantidade = math.min(QUANTIDADE_PERGUNTAS, #indices)
  for i = 1, quantidade do
    perguntas[i] = bancoPerguntas[indices[i]]
  end
end

function encerrarPergunta()
  local q = perguntas[atual]
  contagem = { 0, 0, 0, 0 }
  for _, nome in ipairs(ordem) do
    local j = jogadores[nome]
    if j.resposta then contagem[j.resposta] = contagem[j.resposta] + 1 end
    if j.resposta == q.certa then
      -- Pontuação começa em 1000, caindo até 500 no fim do tempo
      local frac = math.min(j.tempo / q.tempo, 1)
      j.sequencia = j.sequencia + 1
      local bonus = math.min(j.sequencia - 1, 5) * 100 -- bônus por sequência de acertos
      j.ganho = math.floor(1000 * (1 - frac / 2) + 0.5) + bonus
      j.pontos = j.pontos + j.ganho
      publicar("res/" .. nome, "certo " .. j.ganho)
    else
      j.ganho = 0
      j.sequencia = 0
      publicar("res/" .. nome, "errado")
    end
  end
  estado = "resultado"
  avisarEstado()
end

local function ranking()
  -- Retorna uma lista ordenada sem alterar a ordem principal dos jogadores
  local lista = {}
  for _, nome in ipairs(ordem) do table.insert(lista, jogadores[nome]) end
  table.sort(lista, function(a, b) return a.pontos > b.pontos end)
  return lista
end

local function reiniciar()
  -- Mantem os jogadores na sala, mas zera seus resultados para uma nova partida
  for _, nome in ipairs(ordem) do
    local j = jogadores[nome]
    j.pontos, j.sequencia, j.ganho, j.resposta = 0, 0, 0, nil
  end
  atual = 0
  perguntas = {}
  estado = "lobby"
  avisarEstado()
end

local function avancar()
  -- Cada avancar leva o jogo para a proxima etapa do fluxo
  if estado == "lobby" then
    if numJogadores() > 0 then
      sortearPerguntas()
      iniciarPergunta()
    end
  elseif estado == "pergunta" then
    encerrarPergunta()
  elseif estado == "resultado" then
    estado = "placar"
    avisarEstado()
  elseif estado == "placar" then
    if atual < #perguntas then
      iniciarPergunta()
    else
      estado = "fim"
      avisarEstado()
    end
  elseif estado == "fim" then
    reiniciar()
  end
end

------------------------------------------------------------------------
-- Callbacks do LOVE
------------------------------------------------------------------------

function love.load()
  math.randomseed(os.time())
  fontes.titulo  = love.graphics.newFont(60)
  fontes.grande  = love.graphics.newFont(34)
  fontes.media   = love.graphics.newFont(24)
  fontes.pequena = love.graphics.newFont(17)
  love.graphics.setBackgroundColor(0.20, 0.09, 0.38)
  conectar()
end

function love.update(dt)
  cuidarDaRede()
  -- Fecha a pergunta automaticamente quando o tempo definido termina
  if estado == "pergunta" then
    local q = perguntas[atual]
    if love.timer.getTime() - inicioPergunta >= q.tempo then
      encerrarPergunta()
    end
  end
end

function love.keypressed(tecla)
  -- Permite controlar as etapas e participar pelo teclado da tela do jogo
  if tecla == "escape" then
    love.event.quit()
  elseif tecla == "space" or tecla == "return" then
    avancar()
  elseif tecla == "t" and estado == "lobby" then
    if jogadores[TECLADO] then sair(TECLADO) else entrar(TECLADO) end
  else
    local n = tonumber(tecla:match("^kp(%d)$") or tecla)
    if n and n >= 1 and n <= 4 then
      if jogadores[TECLADO] then responder(TECLADO, n) end
    end
  end
end

------------------------------------------------------------------------
-- Desenho
------------------------------------------------------------------------

local function texto(str, fonte, x, y, largura, alinhamento, cor)
  love.graphics.setFont(fonte)
  love.graphics.setColor(cor or { 1, 1, 1 })
  love.graphics.printf(str, x, y, largura, alinhamento or "left")
end

local function alturaTexto(str, fonte, largura)
  local _, linhas = fonte:getWrap(str, largura)
  return #linhas * fonte:getHeight()
end

local function rodape()
  local cor = cliente and { 0.6, 1, 0.6 } or { 1, 0.6, 0.6 }
  texto("Sala: " .. cfg.SALA .. "   ·   " .. statusRede, fontes.pequena, 20, H - 30, W - 40, "left", cor)
end

local function desenharOpcoes(q, revelar)
  -- Mostra as quatro alternativas
  -- No resultado, destaca a correta e os votos
  local gx, gy, gap = 40, 400, 20
  local gw, gh = (W - 80 - gap) / 2, 130
  for i = 1, 4 do
    local col, lin = (i - 1) % 2, math.floor((i - 1) / 2)
    local x, y = gx + col * (gw + gap), gy + lin * (gh + gap)
    local c = CORES[i]
    local a = (revelar and i ~= q.certa) and 0.3 or 1
    love.graphics.setColor(c[1], c[2], c[3], a)
    love.graphics.rectangle("fill", x, y, gw, gh, 14, 14)
    if revelar and i == q.certa then
      love.graphics.setColor(1, 1, 1)
      love.graphics.setLineWidth(5)
      love.graphics.rectangle("line", x, y, gw, gh, 14, 14)
    end
    -- número do botão
    love.graphics.setColor(0, 0, 0, 0.25 * a)
    love.graphics.circle("fill", x + 50, y + gh / 2, 30)
    texto(tostring(i), fontes.grande, x + 20, y + gh / 2 - fontes.grande:getHeight() / 2, 60, "center", { 1, 1, 1, a })
    -- texto da opção
    local tw = gw - 180
    local th = alturaTexto(q.opcoes[i], fontes.media, tw)
    texto(q.opcoes[i], fontes.media, x + 100, y + (gh - th) / 2, tw, "left", { 1, 1, 1, a })
    if revelar then
      texto(tostring(contagem[i]), fontes.grande, x, y + gh / 2 - fontes.grande:getHeight() / 2, gw - 24, "right", { 1, 1, 1, a })
    end
  end
end

local function cabecalho(titulo)
  texto(titulo, fontes.media, 40, 30, W - 80, "left")
end

local function desenharLobby()
  -- Exibe a rede para os celulares e a lista de jogadores conectados
  texto("QUIZ", fontes.titulo, 0, 70, W, "center")
  texto("Conecte o celular na rede Wi-Fi \"" .. cfg.REDE_CELULAR .. "\" e abra 192.168.4.1",
    fontes.media, 0, 160, W, "center", { 1, 1, 1, 0.8 })

  -- jogadores como "chips"
  love.graphics.setFont(fontes.media)
  local x, y = 80, 240
  for _, nome in ipairs(ordem) do
    local w = fontes.media:getWidth(nome) + 40
    if x + w > W - 80 then x, y = 80, y + 60 end
    love.graphics.setColor(1, 1, 1, 0.15)
    love.graphics.rectangle("fill", x, y, w, 46, 23, 23)
    texto(nome, fontes.media, x, y + 8, w, "center")
    x = x + w + 14
  end
  if #ordem == 0 then
    texto("Aguardando jogadores...", fontes.media, 0, 260, W, "center", { 1, 1, 1, 0.5 })
  end

  texto(#ordem .. " jogador(es)", fontes.grande, 0, H - 170, W, "center")
  texto("ESPAÇO para começar   ·   T adiciona jogador de teclado (teclas 1 a 4)",
    fontes.pequena, 0, H - 110, W, "center", { 1, 1, 1, 0.7 })
end

local function desenharPergunta()
  -- Apresenta a pergunta, o tempo restante e quantos jogadores ja responderam
  local q = perguntas[atual]
  local restante = math.max(0, q.tempo - (love.timer.getTime() - inicioPergunta))
  cabecalho("Pergunta " .. atual .. " de " .. #perguntas)

  -- relógio
  local cx, cy, r = W - 80, 50, 36
  love.graphics.setColor(1, 1, 1, 0.15)
  love.graphics.circle("fill", cx, cy, r)
  love.graphics.setColor(1, 1, 1)
  love.graphics.setLineWidth(6)
  local fim = -math.pi / 2 + 2 * math.pi * (restante / q.tempo)
  if restante > 0 then love.graphics.arc("line", "open", cx, cy, r, -math.pi / 2, fim) end
  texto(tostring(math.ceil(restante)), fontes.grande, cx - r, cy - fontes.grande:getHeight() / 2, 2 * r, "center")

  -- cartão com a pergunta
  love.graphics.setColor(1, 1, 1)
  love.graphics.rectangle("fill", 40, 100, W - 80, 270, 16, 16)
  local th = alturaTexto(q.texto, fontes.grande, W - 200)
  texto(q.texto, fontes.grande, 100, 100 + (230 - th) / 2, W - 200, "center", { 0.1, 0.1, 0.1 })

  local responderam = 0
  for _, nome in ipairs(ordem) do
    if jogadores[nome].resposta then responderam = responderam + 1 end
  end
  texto(responderam .. "/" .. #ordem .. " responderam", fontes.pequena, 60, 335, W - 120, "right", { 0.3, 0.3, 0.3 })

  desenharOpcoes(q, false)
end

local function desenharResultado()
  -- Revela a alternativa correta e os pontos ganhos ou respostas incorretas
  local q = perguntas[atual]
  cabecalho("Resposta da pergunta " .. atual)

  love.graphics.setColor(1, 1, 1)
  love.graphics.rectangle("fill", 40, 100, W - 80, 270, 16, 16)
  texto(q.texto, fontes.media, 80, 125, W - 160, "center", { 0.1, 0.1, 0.1 })

  -- quem acertou
  local x, y = 80, 230
  love.graphics.setFont(fontes.media)
  for _, nome in ipairs(ordem) do
    local j = jogadores[nome]
    local rotulo = j.ganho > 0 and (nome .. "  +" .. j.ganho) or (nome .. (j.resposta and "  errou" or "  sem resposta"))
    local w = fontes.media:getWidth(rotulo) + 30
    if x + w > W - 80 then x, y = 80, y + 50 end
    local cor = j.ganho > 0 and { 0.16, 0.55, 0.10 } or { 0.89, 0.11, 0.24 }
    love.graphics.setColor(cor)
    love.graphics.rectangle("fill", x, y, w, 40, 8, 8)
    texto(rotulo, fontes.media, x, y + 6, w, "center")
    x = x + w + 10
  end

  desenharOpcoes(q, true)
  texto("ESPAÇO: placar", fontes.pequena, 0, H - 30, W - 20, "right", { 1, 1, 1, 0.7 })
end

local function desenharRanking(lista, maximo, y0)
  -- Dimensiona as barras de pontuacao em relacao ao primeiro colocado
  local topo = lista[1] and math.max(lista[1].pontos, 1) or 1
  for i = 1, math.min(#lista, maximo) do
    local j = lista[i]
    local y = y0 + (i - 1) * 58
    local larguraMax = W - 520
    local w = math.max(8, larguraMax * j.pontos / topo)
    love.graphics.setColor(1, 1, 1, i == 1 and 0.95 or 0.75)
    love.graphics.rectangle("fill", 300, y, w, 46, 8, 8)
    texto(i .. ".  " .. j.nome, fontes.media, 40, y + 9, 250, "left")
    texto(tostring(j.pontos), fontes.media, 300 + w + 14, y + 9, 200, "left")
  end
end

local function desenharPlacar()
  cabecalho("Placar")
  texto("Placar", fontes.titulo, 0, 60, W, "center")
  desenharRanking(ranking(), 8, 170)
  local dica = atual < #perguntas and "ESPAÇO: próxima pergunta" or "ESPAÇO: resultado final"
  texto(dica, fontes.pequena, 0, H - 30, W - 20, "right", { 1, 1, 1, 0.7 })
end

local function desenharFim()
  local lista = ranking()
  texto("Fim de jogo!", fontes.titulo, 0, 60, W, "center")
  if lista[1] then
    texto("Vencedor: " .. lista[1].nome, fontes.grande, 0, 150, W, "center", { 1, 0.85, 0.2 })
  end
  desenharRanking(lista, 6, 230)
  texto("ESPAÇO: jogar de novo", fontes.pequena, 0, H - 30, W - 20, "right", { 1, 1, 1, 0.7 })
end

function love.draw()
  -- Desenha a tela correspondente ao estado atual da partida
  if estado == "lobby" then desenharLobby()
  elseif estado == "pergunta" then desenharPergunta()
  elseif estado == "resultado" then desenharResultado()
  elseif estado == "placar" then desenharPlacar()
  elseif estado == "fim" then desenharFim()
  end
  if estado == "lobby" or estado == "placar" or estado == "fim" then rodape() end
end
