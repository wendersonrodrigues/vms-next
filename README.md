<p align="center">
  <b>Português</b> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="docs/images/logo.png" alt="Logo do VMS Next, app de videomonitoramento para Mac" width="140">
</p>

<h1 align="center">VMS Next: videomonitoramento para Mac</h1>

<p align="center">
  <b>Veja ao vivo, reproduza gravações e receba alertas das suas câmeras de segurança, direto no Mac.</b><br>
  Funciona com câmeras e NVRs Xiongmai, os usados com iCSee e XMEye,<br>
  e com câmeras IP ONVIF de outras marcas. Código aberto e sem nuvem.
</p>

<p align="center">
  <a href="https://github.com/wendersonrodrigues/vms-next/releases/latest"><img src="https://img.shields.io/github/v/release/wendersonrodrigues/vms-next?label=vers%C3%A3o&color=3550D8" alt="Versão"></a>
  <img src="https://img.shields.io/badge/100%25-Swift-F05138?logo=swift&logoColor=white" alt="100% Swift">
  <img src="https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon-black?logo=apple&logoColor=white" alt="macOS 14+ Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licen%C3%A7a-MIT-555" alt="Licença MIT"></a>
  <img src="https://img.shields.io/badge/idiomas-portugu%C3%AAs%20%C2%B7%20ingl%C3%AAs-2ea44f" alt="Português e inglês">
</p>

<p align="center">
  <a href="#telas-do-app">Telas</a> ·
  <a href="#câmeras-e-nvrs-compatíveis">Compatibilidade</a> ·
  <a href="#instalação-no-mac">Instalação</a> ·
  <a href="#primeiros-passos-ver-suas-câmeras-no-mac">Primeiros passos</a> ·
  <a href="#funcionalidades-de-videomonitoramento">Funcionalidades</a> ·
  <a href="#perguntas-frequentes">Perguntas frequentes</a> ·
  <a href="#próximos-passos">Próximos passos</a> ·
  <a href="#compilar-a-partir-do-código">Compilar</a>
</p>

<p align="center">
  <img src="docs/images/inicio.jpg" alt="Início do VMS Next no Mac, no modo escuro: miniaturas das câmeras, últimos alertas de pessoa e veículo, discos e conexão dos equipamentos" width="100%">
  <br>
  <sub>A tela de Início: temperatura, as câmeras com a miniatura atual, os últimos alertas com foto, a situação dos equipamentos e os discos.</sub>
</p>

O **VMS Next** é um software de videomonitoramento nativo para Mac. VMS é a sigla em inglês para sistema de
gerenciamento de vídeo: o programa que reúne câmeras, gravações e alertas num lugar só.

Ele é para quem já tem câmeras de segurança ou um CFTV com esses equipamentos e quer acompanhar tudo pelo Mac. Você vê
as câmeras ao vivo, encontra o que foi gravado no cartão ou no NVR, recebe um aviso quando aparece uma pessoa ou um
veículo e ajusta os equipamentos Xiongmai sem sair do app.

> [!NOTE]
> **Feito do zero para o Mac.** O VMS Next é escrito em Swift e SwiftUI, roda em Macs com Apple Silicon (arm64) e
> macOS 14 ou mais novo, e decodifica o vídeo pelo hardware do chip M. Ele conversa direto com as câmeras pela rede
> local, sem nuvem e sem o SDK da fabricante.

<table>
  <tr>
    <td width="25%" valign="top">
      <h3>🖥️ Todas as câmeras numa tela</h3>
      Ao vivo, gravações e alertas no mesmo app. O chip da Apple decodifica o vídeo H.264 e H.265, e o app fica leve até com várias câmeras na tela.
    </td>
    <td width="25%" valign="top">
      <h3>🔒 O vídeo fica na sua rede</h3>
      Ele vai direto das câmeras e dos NVRs para o Mac, sem passar pela nuvem. As senhas ficam num cofre criptografado, e a IA que analisa os alertas roda só neste Mac.
    </td>
    <td width="25%" valign="top">
      <h3>🎛️ Câmera e NVR sob controle</h3>
      Imagem, gravação, alarmes, rede e mais nos equipamentos Xiongmai, com busca e uma explicação em cada ajuste. Só aparece o que a câmera tem.
    </td>
    <td width="25%" valign="top">
      <h3>♿ Feito para o macOS</h3>
      Revisto pelas regras da Apple: modo claro e escuro, VoiceOver, atalhos de teclado, alto contraste, português e inglês.
    </td>
  </tr>
</table>

## Telas do app

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/ao-vivo-mosaico.jpg" alt="Mosaico com oito imagens de câmeras de segurança ao vivo e a lista de câmeras e canais do NVR ao lado">
      <p align="center"><sub>Mosaico com a lista de câmeras ao lado e o modelo de tela no alto.</sub></p>
      <h3>Câmeras ao vivo, do seu jeito</h3>
      <p>Veja várias câmeras de segurança ao mesmo tempo. Use um modelo de tela pronto ou monte o seu, arraste as câmeras
      para os quadros e ligue o rodízio de telas. Câmeras de lente dupla viram dois quadros com um só vídeo. Passe o mouse num quadro para ver o nome, <b>PTZ</b>, som, foto e gravar; o controle de
      PTZ fica no pé da lista, com presets e ronda.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/gravacoes.jpg" alt="Reprodução de uma gravação do NVR, com a linha do tempo de movimento e gravação contínua e a lista de arquivos do dia">
      <p align="center"><sub>Linha do tempo do dia, com uma faixa para cada tipo de gravação e o painel Arquivos ao lado.</sub></p>
      <h3>Gravações das câmeras e do NVR na linha do tempo</h3>
      <p>O que foi gravado no cartão da câmera ou no NVR, o dia inteiro numa régua de 0 h a 24 h: <b>movimento</b>, <b>alarme</b>, <b>manual</b> e <b>contínua</b>, cada
      um na sua cor. Clique num ponto para assistir dali, use as setas para ir ao trecho anterior ou ao próximo de um
      tipo e escolha o dia num calendário. Baixe em MP4 ou no formato original, junte
      vários vídeos num arquivo só ou tire uma foto do quadro.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/configuracoes.jpg" alt="Configurações de uma câmera IP: cores da imagem, visão noturna e exposição">
      <p align="center"><sub>Categorias sempre ao lado, com Buscar ajuste no alto.</sub></p>
      <h3>Todas as configurações da câmera e do NVR</h3>
      <p>Nos equipamentos Xiongmai: imagem e visão noturna, exposição, texto na imagem, qualidade do vídeo, gravação, fotos, disco, detecção
      inteligente, alarmes, rede, usuários e manutenção, para a câmera, o NVR ou cada canal. Só aparecem as opções que
      o equipamento tem.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/inicio-claro.jpg" alt="Início do VMS Next no modo claro">
      <p align="center"><sub>A mesma tela de Início no modo claro.</sub></p>
      <h3>Claro, escuro e acessível</h3>
      <p>Segue o tema do Mac ou o que você escolher, com cores que mantêm o contraste nos dois modos. Funciona com o
      VoiceOver e pelo teclado, e fica na barra de menus avisando dos alertas mesmo com a janela fechada.</p>
    </td>
  </tr>
</table>

## Câmeras e NVRs compatíveis

| Equipamento | Com o VMS Next |
|---|---|
| **Câmeras e NVRs Xiongmai**, os usados com iCSee e XMEye | Ao vivo, gravações do cartão e do NVR, alertas, foto, gravação no Mac, PTZ nas câmeras que têm e as telas de configuração de cada equipamento |
| **Câmeras IP ONVIF de outras marcas** | Ao vivo em HD e SD, foto e gravação no Mac. PTZ e alertas nas câmeras que aceitam. As gravações aparecem na linha do tempo quando a câmera grava num NVR Xiongmai cadastrado no app |
| **Não funcionam** | NVRs e DVRs de outras marcas e Macs com processador Intel |

Os recursos mudam de um modelo para outro, e o app mostra só o que o equipamento informa ter. Os nomes iCSee e XMEye
aparecem aqui só para ajudar a reconhecer os equipamentos: o VMS Next é um projeto independente.

## Instalação no Mac

1. Baixe o **`VMS-Next-<versão>.dmg`** na página de [Releases](https://github.com/wendersonrodrigues/vms-next/releases/latest) e abra o arquivo.
2. Na janela que abre, **arraste o VMS Next para a pasta Aplicativos** (a seta mostra o caminho). Depois pode ejetar o "VMS Next" na barra lateral do Finder. Também há um `.zip` para quem preferir.
3. **Primeira abertura:** o app ainda não tem assinatura da Apple, então o macOS avisa que o desenvolvedor não foi identificado. Clique com o **botão direito** no app → **Abrir** → **Abrir**. Se o macOS não oferecer a opção, vá em **Ajustes do Sistema → Privacidade e Segurança** e clique em **Abrir Mesmo Assim**. Isso só é preciso uma vez.
4. Permita o acesso à **Rede local** quando o macOS pedir: é assim que o app fala com as câmeras.
5. Crie o **login do VMS Next** (usuário e senha só deste app). Ele protege o cofre onde ficam as senhas das câmeras.

## Primeiros passos: ver suas câmeras no Mac

1. **Adicionar câmeras e NVRs:** vá em **Dispositivos → Procurar na rede**. Aparecem as câmeras e NVRs Xiongmai da sua rede; clique em **Adicionar…**, confira o nome e digite o **usuário e a senha do equipamento** (os mesmos do iCSee/XMEye). Câmeras IP de outras marcas que falam **ONVIF** também aparecem na busca (ou em **Adicionar → Câmera de outra marca (ONVIF)**). Também dá para adicionar pelo IP com **+ → Nova câmera**.
2. **Ver ao vivo:** clique em **Ao vivo** (⌘2). Escolha o modelo de tela no alto da janela e arraste câmeras da lista para os quadros. Passe o mouse num quadro para ver o nome da câmera e os botões: **PTZ** (nas câmeras que têm), som, foto, gravar no Mac e **abrir em tela única** (duplo clique também abre).
3. **Câmera dupla** (duas imagens uma em cima da outra): botão direito → **Dividir em duas (split virtual)**.
4. **Gravações da câmera ou do NVR:** clique em **Gravações** e escolha a câmera na lista. A linha do tempo mostra o dia; clique num ponto para assistir dali e use a data embaixo para escolher outro dia (o calendário marca os dias com gravação). **Baixar** salva direto na pasta das Preferências, em MP4 ou no original (menu **⋯ → Formato de download**). Câmera sem cartão que grava no NVR: **Editar câmera → Gravações → NVR**.
5. **Alertas:** em **Eventos → Ajustes dos alertas** escolha quais tipos notificam e tocam som, e se a **IA no Mac** analisa a foto de cada alerta. O **Ver gravação** de cada alerta abre a gravação com a agulha no horário dele.
6. **Configurar uma câmera:** passe o mouse no nome da câmera ou do NVR, na lista, e clique no botão de **Configurações**, ao lado do **⋯**. Só aparecem as opções que o equipamento tem.
7. **Preferências (⌘,):** pastas de fotos e downloads, gravação no Mac, tema e segundo plano.

### Solução de problemas

- **"Senha não definida" ou a câmera não conecta:** botão direito na câmera → **Editar…** e confira o usuário e a senha. Depois de uma senha errada, o app espera você corrigir antes de tentar de novo, para a câmera não bloquear o usuário.
- **NVR recusa o login:** no menu de rede do NVR, deixe **Criptografia de rede** em **"Login remoto precisa de criptografia"**.
- **A busca na rede não acha nada:** o Mac precisa estar na mesma rede das câmeras e o VMS Next precisa da permissão de **Rede local** (Ajustes do Sistema → Privacidade e Segurança → Rede Local).
- **Ver as câmeras de fora de casa:** o VMS Next conecta pelo IP. Use uma VPN para a sua rede (por exemplo Tailscale ou WireGuard no roteador).
- **As gravações de uma câmera estão no NVR:** em **Editar câmera → Gravações**, escolha **NVR** (ou **Cartão e NVR**) e o canal do NVR que mostra essa câmera. Nas câmeras ONVIF, basta escolher o canal do NVR.
- **Mudei as câmeras no próprio NVR:** botão direito no NVR → **Sincronizar canais com o NVR…** (ou em Dispositivos). O app mostra o que entra, sai e muda de nome antes de aplicar.
- **Câmera que não manda alertas** (como muitas ONVIF): em **Eventos**, deixe ligado **Detectar movimento no Mac**.
- **Levar para outro Mac:** o **+** ao lado da busca → **Exportar câmeras** e, no outro Mac, **Importar câmeras**. As senhas não vão no arquivo.

## Funcionalidades de videomonitoramento

Tudo o que o VMS Next faz hoje para o monitoramento por câmeras no Mac, tela por tela.

### Menu e lista de câmeras
- **Menu lateral** com ícones de traço, em todas as telas. **Configurações** de cada câmera abre pelo botão ao lado do nome dela, na lista; **Preferências** (do app), pela engrenagem do canto direito, no alto da janela. Um clique no logo mostra a versão.
- **Voltar** (⌘[) e **Avançar** (⌘]) entre as telas, ao lado dos botões da janela.
- **⌃⌘S** esconde e mostra só a lista de câmeras; a escolha vale ao trocar de tela.
- **Busca** na lista (ignora acentos; Esc limpa), com as seções **Câmeras** e **Gravadores**. O **+** fica ao lado da busca.
- Um **ponto** em cada câmera e canal: verde (conectada), vermelho (gravando no Mac) ou cinza (sem resposta ou ainda não verificada). Passe o mouse para ver o menu **⋯**, igual ao botão direito.
- **Equipamentos**, no pé da lista, mostra quantos estão conectados e abre Dispositivos.

### Início
- Painel com **temperatura** da sua cidade, as **câmeras** com miniatura atualizada a cada minuto, os **últimos alertas** com foto, a **situação** dos equipamentos e o **armazenamento** de cada disco, com a origem (HD do NVR ou cartão da câmera) e o tipo de gravação (cíclica ou para quando enche). As miniaturas ficam só na memória do app; nada é gravado no disco. A câmera dividida aparece em dois quadros, como na lista.
- **Conexão de cada equipamento** (conectado, sem conexão e o motivo) com atalhos para o ao vivo e as configurações.

### Ao vivo
- **Modelos de tela**: Auto (todas as câmeras no melhor tamanho), 1, 4, 1 grande + 5, 1 grande + 7, 9 e 16, no alto da janela. Aparece só o escolhido; os outros abrem ao passar o mouse e estão também no menu Mosaico.
- **Arrastar e soltar** câmeras da lista para os quadros; cada modelo guarda as posições.
- **Modelos personalizados**: grade de até 6 × 6 com quadros juntados.
- **Rodízio de telas**: passa sozinho pelas telas escolhidas, com tempo ajustável.
- **Split virtual** para câmeras duplas: uma imagem vira dois quadros (cima e baixo) com um só vídeo da câmera, nomes próprios e o nome oficial sempre junto; o som aparece nas duas metades.
- Imagem limpa: o **nome da câmera** e os botões aparecem ao passar o mouse no quadro: **PTZ**, **som**, **foto**, **gravar no Mac** e **abrir em tela única**. Num quadro pequeno, os que não cabem ficam no botão direito.
- **Zoom digital** em cada quadro e na câmera em tela única: **roda do mouse** mirando onde o mouse está, botões, pinça no trackpad e arrastar.
- **Tela única** com a mesma barra das Gravações: **som**, **HD/SD**, **conversa pela câmera** (microfone do Mac no alto-falante dela), **gravar no Mac**, **foto**, **PTZ**, gravações e configurações da câmera.
- **Câmera dividida** em tela única: a imagem original ou as duas lentes lado a lado, empilhadas ou uma no canto, cada uma com o seu zoom. A escolha é separada da das Gravações.
- **Tela cheia** (**F**) para o mosaico, também com o rodízio ligado, ou para uma câmera só; **Esc** sai.
- **PTZ** no pé da lista de câmeras, uma câmera por vez: 8 direções, zoom óptico, íris, foco, passo, **presets** e **ronda** (com janela de edição), escolhidos numa lista. Inverter esquerda/direita e cima/baixo por câmera. O botão só aparece nas câmeras com PTZ (automático ou escolhido em Editar câmera).
- **Áudio** G.711 das câmeras, um som por vez.
- Lista de câmeras **reordenável** arrastando; NVR como grupo com seus canais, que podem ser **sincronizados** com o que está configurado no NVR.
- **Câmeras ONVIF** (outras marcas): ao vivo, HD/SD, foto, gravação no Mac e **PTZ**, inclusive nas câmeras que só aceitam o PTZ do jeito do NVR (como a Yoosee).
- **Modelo de tela por mosaico**: todas as câmeras e cada NVR guardam o modelo escolhido nele.
- Vídeo H.264 e H.265 por RTSP ou pelo protocolo Xiongmai, com reconexão automática.

### Modo coluna
- As câmeras ficam empilhadas numa **coluna estreita na lateral da tela**, por cima dos outros apps, só com as imagens (vídeo leve, SD); o alfinete deixa a coluna na frente ou não, e a engrenagem escolhe quais câmeras mostrar.
- Um clique numa câmera da coluna a abre **grande ao lado**, com zoom, som, falar pela câmera, HD/SD, foto, gravar no Mac e PTZ; clique de novo, X ou Esc fecham.
- Nas miniaturas: **zoom pela roda do mouse** e, ao passar o mouse, selo SD e **botão de som**.
- Troca de modo pelo tamanho da janela (estreitar até aparecer o aviso; alargar volta ao app completo) ou por **⌥⌘K**, em Mosaico › Modo coluna.

### Gravações
- A câmera vem da lista ao lado e a busca do dia é automática.
- **Linha do tempo** de 0 h a 24 h com uma faixa por tipo (alarme, movimento, manual e contínua), hora ao passar o mouse e clique para assistir. Num trecho que ainda não está no Mac, o primeiro clique toca do início e o segundo vai ao ponto clicado; clicar numa faixa toca aquele tipo, e a faixa que não está tocando fica apagada.
- **Zoom na linha do tempo** com a roda do mouse ou em 24 h, 6 h, 1 h e 15 min; para andar pelo dia, arraste a linha, use **‹ ›** ou a miniatura do dia. No NVR com muitos canais, a roda sobre eles rola a lista; use ⌘ com a roda ou a régua para o zoom.
- **Anterior e próximo** seguem o tipo que está tocando; clique no nome da faixa (Movimento, por exemplo) para andar por outro tipo.
- Barra de data com **‹ ›** de dia em dia, **calendário** que marca os dias com gravação e os dias com vídeo baixado, **Hoje** e o painel **Arquivos** ao lado do vídeo.
- **Tags** nos vídeos: criar, buscar e tirar; clicar numa tag lista os vídeos com ela, de qualquer dia. Trechos com tag ganham uma marca na linha do tempo.
- **Origem das gravações** por câmera: cartão, NVR ou os dois (chave **NVR | Cartão**); câmeras ONVIF gravadas no NVR buscam no canal dele.
- Vídeo **principal ou extra**, busca de **fotos**, **zoom na linha do tempo** e **baixar de novo** o que ficou incompleto. Com o NVR escolhido na lista, uma linha por canal.
- Vindo de um alerta, **marca vermelha** no horário dele e a agulha já posicionada ali.
- Reprodução com pausa, saltos de 10 s, avanço **quadro a quadro**, barra de tempo com o **buffer** (o quanto do vídeo já chegou), velocidade de ½× a 8×, som e **tela cheia**; os controles se ajustam em janelas estreitas.
- **Horário digitado**: escreva 14:32 e tecle Enter para ir direto a ele. Sem gravação ali, toca o próximo trecho e avisa.
- **Câmera dividida**: a imagem original ou as duas lentes lado a lado, empilhadas ou uma no canto, cada uma com o seu zoom. Escolhendo uma lente na lista, só ela aparece.
- **Ajuste de imagem** só na tela: brilho, contraste, nitidez e saturação, com **Resetar**. A foto e o vídeo baixado não mudam.
- **Download em MP4 ou no original** direto na pasta das Preferências, com câmera, dia, horário e tipo no nome. O **MP4** abre em qualquer programa (vídeo sem recomprimir e som em AAC); o **original** é o arquivo como o equipamento manda (.h264 ou .h265), e também toca no app.
- **Juntar em 1 arquivo**: escolha dois ou mais vídeos e faça um só, na ordem do horário. Se algum não chegar, nada sai pela metade.
- **Zoom digital** e **foto do quadro**, inteira ou só da parte ampliada.
- **Um trecho atrás do outro**: ao fim de um trecho, o próximo toca sozinho, com a mesma velocidade e o mesmo som; num intervalo sem gravação, um aviso oferece **Continuar** no trecho ou no dia seguinte.
- **Painel Arquivos** ao lado do vídeo, com a capa de cada vídeo, filtro por tipo e a fila de downloads. Um disco marca o que já está no Mac, com o formato ao lado, e uma nuvem marca o que só está no equipamento. Em **Expandir**, uma tabela para escolher vários e baixar de uma vez.
- **Downloads em fila**, um por vez em cada equipamento, com lugar na fila, porcentagem, velocidade e tempo que falta. O **▶** toca o arquivo pronto no app, e a lupa mostra no Finder. Se a conexão cai, o app tenta de novo sozinho e **continua de onde parou**. **Baixados** mostra só o que já está no Mac, mesmo com o equipamento desligado; um download que para no meio é avisado e não vira um arquivo cortado.
- **Tag no segundo exato**: a tag marca também o ponto do vídeo, e a marca na linha do tempo toca dali.
- **Vídeos assistidos** ficam guardados até a próxima abertura do app, no limite escolhido em Preferências; rever não busca de novo no equipamento.
- **Prévia** ao passar o mouse na linha do tempo e na barra de tempo, só com o que já está no Mac.
- **Gerar miniaturas**: guarda no Mac o primeiro quadro de cada vídeo do dia, um por vez, começando pelos alarmes e movimentos. Só quando você clica; espera se você abrir um vídeo ou baixar do mesmo equipamento, e pode ser parado. **Medir miniaturas…**, no menu **⋯**, mostra quanto o equipamento demora.

### Gravação no Mac
- Botão **Gravar** em cada câmera: grava o vídeo principal em MP4 no disco do Mac.
- **Gravação automática** por horário, para todas as câmeras ou só as escolhidas.
- Arquivos de 5 a 120 minutos, reserva de espaço livre e, com o disco cheio, parar ou apagar as mais antigas.

### Eventos
- Alertas das câmeras e do NVR, **guardados no Mac** entre aberturas, como um gerenciador de alarmes.
- **IA no Mac** (Vision do macOS, sem internet e sem baixar modelo): antes de avisar, o app pega uma foto da câmera e procura **pessoas, rostos, veículos, cães e gatos** e placas; o alerta diz o que apareceu ("Pessoa", "Veículo · carro") e a notificação leva a foto.
- **Gravidade** automática (alta, média, baixa), que dá para trocar à mão; movimento sem nada na foto vira **provável falso alarme** (pode ficar só no histórico).
- **Alertas ONVIF** (movimento, pessoa, câmera tampada) e **detecção de movimento no Mac** para câmeras que não mandam alertas, com sensibilidade ajustável.
- **Foto do alerta ampliada** com setas para passar de um alerta a outro e **Salvar foto…**.
- Em cada alerta: **Ver gravação** (gravação com a agulha no horário do alerta), **ao vivo**, **nota** e **soneca** (15 min a até amanhã, de um tipo ou de todos os alertas da câmera).
- Filtros por gravidade, sem os prováveis falsos alarmes e só os com nota; o fim do alarme vira a duração.
- **Notificações do macOS** e **som no Mac** por tipo de alerta (sons do sistema ou arquivo próprio).
- **Alertas repetidos juntados** quando a mesma câmera avisa por ela e pelo NVR.
- **Registro**: o que aconteceu no app (entradas, configurações alteradas, reinícios, fotos, downloads) e o registro guardado em cada equipamento, com filtro por data e tipo e exportação em CSV.
- **Painel do alerta** ao lado da lista (embaixo, em janela estreita). As **setas do teclado** andam pela lista.
- **Filtro pela lista de câmeras**: escolha uma câmera para ver só os alertas dela. A câmera e o canal do NVR ligado a ela contam como uma só. Um **×** volta a mostrar todas.
- Alertas agrupados por **período do dia** (hoje de manhã, ontem e assim por diante).
- A **contagem de alertas novos** fica no menu lateral, em Eventos.

### Dispositivos
- **Procurar na rede**: encontra câmeras e NVRs Xiongmai da rede local, com IP, MAC e CloudID, e câmeras **ONVIF** de outras marcas.
- Lista dos equipamentos cadastrados, com editar, configurações e **Sincronizar canais…** nos NVRs.
- **Importar e exportar** a lista de câmeras para outro Mac (sem as senhas).
- Senha salva visível no editor (botão de olho).
- **Tabela** com nome, tipo, endereço IP, situação e **Grava em** (Cartão, NVR, Cartão e NVR, HD do NVR ou Sem cartão). Em janela estreita, tipo e local descem para baixo do nome, e os botões de cada linha viram um menu **⋯**.
- **Procurar na rede** e **Adicionar** ficam na barra da janela.

### Configurações (das câmeras)
Configurações embutidas na janela, para a câmera, o NVR ou o canal escolhido na lista. As categorias ficam sempre ao lado da lista de equipamentos, com **Buscar ajuste** no alto, e a tela continua a mesma ao trocar de câmera. Os ajustes curtos ficam lado a lado e acompanham a largura da janela. Em janela estreita (menos de 980 pontos), a lista de equipamentos se recolhe e o botão dela a traz de volta no lugar das categorias. Só aparecem as telas e opções que o equipamento informa ter (capacidades `SystemFunction`, `EncodeCapability` e outras). Cada tela mostra só os ajustes: a explicação aparece no **ⓘ** ao lado.

- **Imagem e visão noturna**: brilho, contraste, saturação, matiz, espelhar, virar, contraluz, anti-cintilação e os modos de visão noturna (colorida, infravermelha e luz dupla), com a **foto da própria câmera** como prévia (cores e espelhamento na hora, antes de salvar); sem foto, a ilustração de cada ajuste.
- **Exposição e ajustes finos**: modo de exposição com os tempos da câmera, ganho, faixa dinâmica (WDR), ruído, estilo e filtro IR.
- **Texto na imagem** e máscaras de privacidade.
- **Qualidade do vídeo e som**: seletor de canal (câmeras de lente dupla), compressão (H.265X/H.265), resolução, qualidade, FPS, CBR/VBR, taxa de bits, intervalo de quadro, áudio, perfil e Smart Encode (H265AI), com aviso para reiniciar.
- **Volume** do alto-falante e do microfone da câmera, com redução de ruído.
- **Gravação** com agenda semanal pintável, **Fotos automáticas** e **Disco / cartão**.
- **Alarmes**: detecção inteligente com área e linha de aviso e a **voz do aviso** (qual voz, repetição e horários), **detecção de rosto**, perda de vídeo, câmera bloqueada, veículos, problemas no equipamento (com reiniciar quando o cartão falhar), saída de alarme e **alarme manual**.
- **Câmeras e canais** (NVR): câmera de cada canal com **+** (pôr câmera), engrenagem (trocar câmera ou acesso) e **X** (tirar do NVR) em cada linha, procurar câmeras na rede do NVR, estado e modo dos canais.
- **Equipamento**: sistema e horário (com fuso horário e servidor de horário), manutenção, usuários, restaurar padrão, **rede** (interface, DHCP, DNS, portas TCP/HTTP/ONVIF, download rápido e política de transmissão), **Wi-Fi** (procurar redes e trocar de rede com segurança), serviços de rede (nuvem, RTSP, filtro de IP, **e-mail e FTP com teste**, **DDNS**, **UPnP**, notificações no celular), **PTZ por cabo** (RS485) e informações.
- **Diagnóstico** em JSON (sem senhas) em cada tela, e **Capacidades…** e **Varredura completa…** em Informações.
- **Salvar** só acende com mudança; no NVR, com **Todos** escolhido, fica sempre aceso, porque copia o ajuste para todos os canais.
- Mudança não salva ao trocar de tela não se perde: embaixo aparece o aviso "as mudanças não foram salvas", por 1 minuto, com **Salvar agora**. Valor inválido: o aviso diz qual é e não oferece salvar.

### Acessibilidade e teclado
Interface revista pelas regras da Apple para o macOS.
- Cores com contraste mínimo também no modo claro e reforçadas com **Aumentar contraste**; respeita **Reduzir movimento**.
- **VoiceOver** em português em todos os botões, nos quadros de vídeo (estado e ações), no PTZ, na agenda e nos editores.
- Atalhos: **⌘,** Preferências · **⌘1–⌘6** telas · **⌥⌘← ⌥⌘→** páginas do mosaico · **⌥⌘↑** voltar ao mosaico · **⌥⌘R** rodízio · no Ao vivo **F** (tela cheia) e **Esc** (sair dela ou voltar ao mosaico) · nas Gravações **espaço**, **← →**, **, .** (quadro a quadro), **⇧← ⇧→** (trecho anterior e próximo), **F** (tela cheia), **Esc**, **T** (tags) e **⌘D** · **⌘R** recarregar as configurações.

### Barra de menus
- Últimos alertas, com os repetidos seguidos juntados numa linha só.
- Botões em ícone: abrir o app, ligar e desligar os alertas, **câmeras silenciadas** (escolher de quais receber alertas), opções e sair.

### Preferências
Uma seção por vez, na lista ao lado: Aparência, Arquivos, Gravação no Mac, Ao abrir o app, Captura automática, Alertas e Segundo plano.

- **Idioma**: português ou inglês (ou igual ao Mac); o app reinicia no idioma escolhido.
- Tema claro, escuro ou igual ao Mac.
- Pastas de fotos, downloads e gravações, e se pergunta onde salvar.
- Voltar para onde parei, lembrar login, acertar o relógio das câmeras, qualidade ao abrir uma câmera.
- Captura automática de fotos, quantos alertas guardar e por quanto tempo guardar o registro.
- Segundo plano: ícone na barra de menus, alertas com a janela fechada, abrir junto com o Mac e esconder do Dock.

### Segurança
- Tudo roda na **rede local**; nada vai para a nuvem.
- Login no app e senhas das câmeras num **cofre criptografado** (AES-GCM, chave derivada da senha do VMS Next), só neste Mac.
- Depois de uma senha recusada, o app **não repete o login** até a senha ser trocada, para a câmera não bloquear o usuário.
- Configurações gravadas no modo *ler, alterar e devolver*: campos que o app não conhece são preservados.
- Diagnósticos e exportações nunca incluem senhas.

## Perguntas frequentes

### O que é o VMS Next?
É um software de videomonitoramento (VMS) para Mac. Com ele você vê as câmeras ao vivo, reproduz e baixa gravações, recebe alertas e configura os equipamentos Xiongmai. O código é aberto, com licença MIT.

### Como ver no Mac as câmeras que uso no iCSee ou no XMEye?
Com o Mac na mesma rede das câmeras, abra **Dispositivos → Procurar na rede**, clique em **Adicionar…** e digite o usuário e a senha do equipamento. O passo a passo está em [Primeiros passos](#primeiros-passos-ver-suas-câmeras-no-mac). O VMS Next não tem relação com esses aplicativos.

### Funciona com câmeras de outras marcas?
Sim, com câmeras IP que falam ONVIF: ao vivo, foto e gravação no Mac, mais PTZ e alertas nas que aceitam. As gravações do cartão dessas câmeras não aparecem no app. Para guardar o vídeo, grave no próprio Mac ou num NVR Xiongmai cadastrado no app.

### Funciona com o meu NVR ou DVR?
Com NVRs Xiongmai, sim: canais ao vivo, gravações, alertas e configurações. Gravadores de outras marcas não funcionam. DVRs Xiongmai não foram testados. Se o seu CFTV mistura marcas, as câmeras ONVIF podem ser adicionadas direto no app, sem passar pelo gravador.

### Precisa de internet ou de nuvem?
O vídeo não passa pela nuvem: vai direto da câmera ou do NVR para o Mac, pela rede local. A IA que analisa os alertas também roda no Mac. A temperatura da tela de Início é que vem de um serviço de previsão do tempo na internet.

### Dá para ver as câmeras de fora de casa?
Só com uma VPN até a sua rede, por exemplo Tailscale ou WireGuard. O app não tem acesso remoto próprio.

### Em que formato as gravações são baixadas?
Em MP4, que abre em qualquer programa, ou no original do equipamento (.h264 ou .h265), que também toca no app. Você pode juntar vários vídeos num arquivo só.

### Roda em Mac Intel, Windows ou iPhone?
Não. O VMS Next é só para Mac com Apple Silicon e macOS 14 ou mais novo.

### Por que o macOS mostra um aviso na primeira vez que abro o app?
Porque o app ainda não tem assinatura da Apple. Veja em [Instalação no Mac](#instalação-no-mac) como abrir. Isso só é preciso uma vez.

## Próximos passos

O que está nos planos (ideias e pedidos são bem-vindos nas *Issues*):
- PTZ pelas setas do teclado e **Return** para abrir a câmera escolhida no mosaico.
- **Delete** para apagar itens nas configurações (máscaras, usuários, passos do rodízio).
- Opção **H265+** da codificação inteligente e conferência do perfil de codificação em mais modelos.
- **Filtro de IP** e **horário de verão** editáveis.
- Trocar o IP de uma câmera pelo NVR e **atualizar o firmware** pelo app.
- Mais preferências (conectar sozinho, trocar HD/SD automático).
- **YOLOX-Tiny** (Core ML) como opção da IA, para achar veículos pequenos e contar cada um.
- Reconhecer **pessoas conhecidas** pelo rosto e detectar **sons** (vidro quebrando, latido, sirene) nos alertas.
- Testes com mais modelos de câmeras e NVRs Xiongmai.

## Requisitos

- Mac com **Apple Silicon**.
- **macOS 14** ou mais novo (foto do quadro: macOS 14.4).
- Para compilar: Swift 6 (Command Line Tools ou Xcode).
- NVRs com **Criptografia de rede** em "Login de rede precisa de criptografia" recusam o app; use "Login remoto precisa de criptografia".

## Traduções

O português é o idioma original: os textos do código são as chaves. O inglês fica em
`Resources/en.lproj/Localizable.strings`. Texto novo na tela precisa passar pela tradução: literal direto em
`Text`, `Button`, `Label`, `.help` e parecidos, ou `String(localized: "...")` quando vai para uma variável. Para
listar os textos, compile com `-Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc <pasta>`.

Este README também tem as duas línguas: ao mudar o `README.md`, atualize o [README.en.md](README.en.md).

## Compilar a partir do código

```bash
./scripts/bundle.sh
open "build/VMS Next.app"
```

O script compila em modo release para arm64 e monta `build/VMS Next.app` com assinatura ad-hoc, os ícones, as imagens de exemplo e a tradução dos menus. Na primeira execução, o macOS pede acesso à **rede local**, necessário para falar com as câmeras.

Para rodar os testes: `swift test`.

O projeto é um Swift Package (`Package.swift`) e também abre direto no Xcode.

## Como funciona

| Camada | Pasta | Responsabilidade |
|---|---|---|
| App | `Sources/VMSNext/App` | Janela principal, Início, menu lateral de ícones, Dispositivos, preferências, tema, modelos de tela e rodízio |
| Streaming | `Sources/VMSNext/Streaming` | Cliente RTSP próprio (Digest, TCP interleaved), SDP e depacketização RTP H.264/H.265 |
| Vídeo | `Sources/VMSNext/Video` | `CMSampleBuffer`, exibição em `AVSampleBufferDisplayLayer`, vídeo compartilhado entre quadros, split, zoom, foto e gravação no Mac |
| Áudio | `Sources/VMSNext/Audio` | Decodificação G.711 e reprodução |
| DVRIP | `Sources/VMSNext/DVRIP` | Protocolo da Xiongmai (porta 34567): login, comandos, configurações em JSON e busca na rede (porta 34569) |
| PTZ | `Sources/VMSNext/PTZ` | Comandos `OPPTZControl`, presets e ronda |
| Reprodução | `Sources/VMSNext/Playback` | Busca (`OPFileQuery`), conexão de mídia, parser dos quadros Xiongmai, player, download em MP4 ou no original e junção de vídeos |
| ONVIF | `Sources/VMSNext/ONVIF` | Câmeras de outras marcas: busca (WS-Discovery), SOAP com WS-Security, perfis, RTSP, PTZ e eventos |
| Alarmes | `Sources/VMSNext/Alarms` | Alertas (`GUARD` e ONVIF), detecção de movimento no Mac, notificações, sons, histórico e registro |
| Configurações | `Sources/VMSNext/Settings` | Telas de configuração, formulários a partir das capacidades do equipamento e diagnóstico |
| Modelos | `Sources/VMSNext/Models` | Câmeras (`cameras.json` em Application Support), cofre de senhas (`vault.json`) e modelos de tela |

As notas técnicas do protocolo estão em [docs/PROTOCOLO.md](docs/PROTOCOLO.md).

## Publicar uma versão

A versão fica num lugar só, o `Resources/Info.plist`: o app inteiro (coluna lateral, Início, Ajuda e Sobre) lê dali. Para trocar:

```bash
./scripts/set-version.sh 1.2.0          # ou 1.2.0-beta.1 para versão de testes (vai como pré-lançamento)
```

O `release.sh` compila, monta o app e gera o instalador `build/VMS-Next-<versão>.dmg` (janela de arrastar para Aplicativos, feita pelo `make-dmg.sh`) e o `build/VMS-Next-<versão>.zip` com o resumo (SHA-256) para anexar a um Release no GitHub. As novidades de cada versão ficam no [CHANGELOG.md](CHANGELOG.md).

```bash
./scripts/release.sh
```

## Contribuir

Ideias, problemas e melhorias são bem-vindos pelas *Issues* e *Pull Requests* do GitHub. Para investigar um modelo de câmera novo, use o botão **Diagnóstico…** das telas de configuração e **Capacidades…** em Informações (nenhum deles mostra senhas).

## Licença

[MIT](LICENSE): pode usar, copiar, modificar e distribuir, inclusive em projetos comerciais, mantendo o aviso de copyright.

## Créditos

Criado por **Wenderson Rodrigues**. Ícones e imagens de exemplo gerados no Magnific. Protocolo das câmeras estudado com o [REA](https://github.com/morluto/rea) e o Hopper.

## Aviso

Projeto independente, sem relação com a Xiongmai nem com iCSee, XMEye ou ONVIF. Esses nomes pertencem aos seus donos e aparecem aqui só para identificar os equipamentos compatíveis. Feito para controlar equipamentos próprios na rede local.
