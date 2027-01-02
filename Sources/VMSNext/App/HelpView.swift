import SwiftUI

/// Ajuda do VMS Next (menu Ajuda): versão, criador, licença e um guia rápido.
struct HelpView: View {
    private var version: String { AppInfo.fullVersion }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    AppLogo(size: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("VMS Next").font(.largeTitle.weight(.bold))
                        Text("Versão \(version)").foregroundStyle(.secondary)
                        Text("Criado por Wenderson Rodrigues")
                        HStack(spacing: 12) {
                            Link("Projeto no GitHub", destination: NavigationRail.githubURL)
                            Link("Licença MIT (código aberto)", destination: NavigationRail.githubURL.appendingPathComponent("blob/main/LICENSE"))
                        }
                    }
                }
                Divider()
                section(String(localized: "Primeiros passos"), [
                    String(localized: "Dispositivos → Procurar na rede encontra as câmeras e NVRs Xiongmai da sua rede. Clique em Adicionar… e digite o usuário e a senha do equipamento."),
                    String(localized: "Câmeras de outras marcas que falam ONVIF também aparecem na busca. Elas têm ao vivo, foto e gravação no Mac e, nas que aceitam, PTZ e alertas."),
                    String(localized: "Cada mosaico (todas as câmeras e cada NVR) guarda o modelo de tela escolhido nele."),
                    String(localized: "Mudou câmeras no próprio NVR? Botão direito no NVR → Sincronizar canais com o NVR… atualiza a lista do app."),
                    String(localized: "As senhas ficam num cofre criptografado só deste Mac. Para levar a lista a outro Mac, use o + ao lado da busca → Exportar câmeras (as senhas não vão junto)."),
                ])
                section(String(localized: "Dispositivos"), [
                    String(localized: "Dispositivos mostra os equipamentos numa tabela, com nome, tipo, endereço IP, situação e onde grava."),
                    String(localized: "Situação: Conectado, Sem conexão ou Não verificado. Grava em mostra Cartão, NVR, Cartão e NVR, HD do NVR, Sem cartão ou Sem disco. Quando o equipamento não responde ou não informa, mostra —."),
                    String(localized: "O NVR só conta para a câmera ligada a um canal dele no app."),
                    String(localized: "Procurar na rede e Adicionar ficam na barra da janela."),
                    String(localized: "Em janela estreita, tipo e local de gravação descem para baixo do nome, e os botões de cada linha viram um menu ⋯."),
                ])
                section(String(localized: "Início"), [
                    String(localized: "O Início mostra cada câmera com uma miniatura que atualiza a cada minuto, e os últimos alertas com foto. As miniaturas ficam só na memória: nada é gravado no disco."),
                ])
                section(String(localized: "Menu e lista de câmeras"), [
                    String(localized: "O menu lateral à esquerda aparece em todas as telas, com ícones de traço. As Preferências do app ficam na engrenagem do canto direito, no alto da janela. Um clique no logo, no pé do menu, mostra a versão."),
                    String(localized: "⌃⌘S esconde ou mostra só a lista de câmeras. A escolha vale ao trocar de tela."),
                    String(localized: "A busca da lista ignora acentos; Esc limpa. O + ao lado dela adiciona câmeras ou importa e exporta a lista."),
                    String(localized: "Cada câmera e canal tem um ponto: verde, conectada; vermelho, gravando no Mac; cinza, sem resposta ou ainda não verificada."),
                    String(localized: "Passe o mouse sobre uma câmera para abrir o menu ⋯, igual ao botão direito. Remover pede confirmação."),
                    String(localized: "Equipamentos, no pé da lista, mostra quantos estão conectados e abre Dispositivos."),
                ])
                section(String(localized: "Ao vivo"), [
                    String(localized: "No alto da janela ficam os modelos de tela, as páginas e o rodízio. Aparece só o modelo escolhido; passe o mouse nele para ver os outros. Num modelo, arraste câmeras da lista para os quadros. Em janela estreita, os modelos viram um menu."),
                    String(localized: "Passe o mouse num quadro para ver o nome da câmera e os botões: PTZ, som, foto, gravar no Mac e abrir em tela única. Num quadro pequeno, os que não cabem continuam no botão direito."),
                    String(localized: "Duplo clique num quadro abre a câmera em tela única. Embaixo dela ficam som, HD/SD, falar (o microfone do Mac sai no alto-falante da câmera), gravar no Mac, foto, PTZ, gravações e configurações."),
                    String(localized: "Zoom digital: roda do mouse em cima do quadro (amplia onde o mouse está), pinça no trackpad ou os botões da lateral; arraste para mover."),
                    String(localized: "PTZ: o botão PTZ do quadro abre o controle no pé da lista de câmeras, com setas, zoom, foco, presets e ronda."),
                    String(localized: "Câmeras duplas: botão direito → Dividir em duas (split virtual)."),
                    String(localized: "Câmera dividida em tela única: no alto à direita dá para ver a imagem original ou pôr as lentes lado a lado, empilhadas ou uma no canto."),
                    String(localized: "Teclas: F liga a tela cheia, no mosaico ou numa câmera só. Esc sai dela; fora da tela cheia, Esc volta da câmera ao mosaico."),
                ])
                section(String(localized: "Modo coluna"), [
                    String(localized: "Abre pelo botão do modo coluna no alto do mosaico, pelo menu Mosaico › Modo coluna (⌥⌘K) ou pela barra de menus."),
                    String(localized: "As câmeras ficam empilhadas numa coluna à direita da tela, por cima dos outros apps. O alfinete liga e desliga essa sobreposição."),
                    String(localized: "A engrenagem escolhe quais câmeras mostrar, encaixar todas na altura e deixar os nomes sempre visíveis."),
                    String(localized: "Clique numa câmera para expandi-la ao lado, com zoom (roda do mouse ou pinça), som, falar, HD/SD, foto, gravar no Mac e PTZ."),
                    String(localized: "Clique de novo, no X ou em Esc para fechar a câmera expandida. O botão de quadradinhos volta ao app completo."),
                    String(localized: "Também dá para trocar pelo tamanho: estreite a janela do app até aparecer o aviso e solte para entrar no modo coluna; alargue a coluna para voltar ao app completo."),
                ])
                section(String(localized: "Gravações"), [
                    String(localized: "Escolha a câmera na lista: a linha do tempo mostra o dia, com uma faixa e uma cor por tipo (alarme, movimento, manual, contínua). Num trecho que já está no Mac, o clique toca daquele ponto. No que ainda está no equipamento, o primeiro clique toca do início e o segundo vai ao ponto."),
                    String(localized: "Com a linha do tempo ampliada, arraste para os lados, use ‹ › ao lado do zoom ou a barra embaixo dela para andar pelo dia."),
                    String(localized: "Anterior e próximo seguem o tipo que está tocando. Para andar por outro tipo, clique no nome da faixa (por exemplo, Movimento)."),
                    String(localized: "Digite um horário no campo do relógio e tecle Enter para ir direto a ele. Sem gravação naquele horário, toca o próximo trecho e avisa."),
                    String(localized: "A data abre o calendário, que marca os dias com gravação e os dias com vídeo baixado."),
                    String(localized: "Quando um trecho acaba, o próximo toca sozinho. Se houver um intervalo sem gravação, o botão Continuar leva ao trecho seguinte ou ao dia seguinte."),
                    String(localized: "Arquivos abre a lista do dia ao lado do vídeo. Em Expandir, ela vira uma tabela: escolha vários com ⌘ ou ⇧ e clique em Baixar, ou em Juntar em 1 arquivo para fazer um vídeo só com eles, na ordem do horário."),
                    String(localized: "Os downloads esperam numa fila, um por vez em cada equipamento; os canais de um NVR dividem a mesma vez. A lista mostra o lugar, a porcentagem e o formato de cada vídeo; clique no ícone para cancelar. Pronto, o ▶ toca o arquivo no app e a lupa mostra no Finder. Se a conexão cai, o app tenta de novo sozinho e continua de onde parou. O botão Baixados mostra só o que já está no Mac, mesmo com o equipamento desligado."),
                    String(localized: "Uma tag colocada com o vídeo aberto marca também aquele segundo. Clique na marca na linha do tempo para tocar dali; o botão direito tira a marca."),
                    String(localized: "O que você assiste fica guardado até a próxima abertura do app, e rever não busca de novo no equipamento. O limite fica em Preferências, Arquivos."),
                    String(localized: "Câmera dividida: a câmera inteira mostra a imagem original. No alto à direita do vídeo dá para pôr as lentes lado a lado, empilhadas ou uma no canto (clique nela para trocar). Para ver uma só, escolha a lente na lista."),
                    String(localized: "Ajuste de imagem muda brilho, contraste, nitidez e saturação só na tela, em todos os vídeos, até você clicar em Resetar. A foto e o vídeo baixado não mudam."),
                    String(localized: "Um clique na imagem também toca e pausa. Teclas: espaço toca e pausa, ← e → andam 10 s, vírgula e ponto andam um quadro, ⇧← e ⇧→ vão ao trecho anterior e ao próximo, F liga a tela cheia, Esc sai dela, T abre as tags e ⌘D baixa."),
                    String(localized: "Baixar salva direto na pasta das Preferências; os baixados mostram o ícone de disco e o formato do arquivo, e a nuvem marca os que só estão no equipamento. Formato de download, no menu ⋯, escolhe entre MP4, que abre em qualquer programa, e o original do equipamento (.h264 ou .h265). Tags marcam vídeos para achar depois, de qualquer dia."),
                    String(localized: "Gerar miniaturas guarda no Mac o primeiro quadro de cada vídeo do dia, começando pelos alarmes e movimentos. Se você abrir um vídeo ou baixar do mesmo equipamento, ele espera e depois continua. Trocar de câmera, dia, origem, stream ou tela para a geração; as prontas ficam."),
                    String(localized: "Medir miniaturas, no menu ⋯, cronometra quanto o equipamento leva para entregar o primeiro quadro de até 10 vídeos do dia. Abrir um vídeo interrompe a medição."),
                    String(localized: "Câmera sem cartão que grava no NVR: Editar câmera → Gravações → NVR (ou Cartão e NVR, com a chave para trocar)."),
                ])
                section(String(localized: "Eventos e alertas"), [
                    String(localized: "Antes de avisar, a IA do Mac (Vision, sem internet) analisa a foto do alerta e diz o que apareceu: pessoa, veículo, animal. Movimento sem nada vira provável falso alarme."),
                    String(localized: "Cada alerta tem gravidade, nota, soneca e Ver gravação, que abre a gravação com a agulha no horário do alerta (marca vermelha na linha do tempo)."),
                    String(localized: "Um clique na foto do painel abre a foto do alerta ampliada; nela, ← e → passam para o alerta anterior ou o próximo. Câmeras que não mandam alertas podem ter o movimento detectado pelo Mac (Eventos → Câmeras sem alertas)."),
                    String(localized: "O painel mostra o alerta escolhido, ao lado da lista (embaixo, em janela estreita). As setas do teclado andam pela lista. Escolha uma câmera na lista de câmeras para ver só os alertas dela; o × do aviso \"Só\" mostra todas."),
                    String(localized: "Na barra de menus: últimos alertas, ligar e desligar os avisos e escolher as câmeras silenciadas. Registro mostra o que aconteceu no app e nos equipamentos."),
                    String(localized: "A contagem de alertas novos fica em Eventos, no menu lateral."),
                ])
                section(String(localized: "Configurações e preferências"), [
                    String(localized: "Configurações: passe o mouse no nome da câmera ou do NVR, na lista, e clique no botão ao lado do ⋯ (ou ⌘6). Os ajustes vêm organizados por assunto. Só aparecem as opções que o equipamento tem."),
                    String(localized: "Buscar ajuste, no alto das categorias, acha uma opção pelo nome ou pela explicação. Return abre o primeiro resultado e nunca salva a tela aberta."),
                    String(localized: "Números se digitam na caixa, que já mostra a unidade. O ⓘ diz a faixa aceita; um número fora dela vira o limite mais próximo. Return confirma."),
                    String(localized: "Salvar, embaixo à direita, fica aceso só com mudança. No NVR, com “Todos” escolhido, fica sempre aceso, porque copia o ajuste para todos os canais. Recarregar (⌘R) lê o equipamento de novo."),
                    String(localized: "Se você troca de tela com mudança não salva, a mudança fica guardada: embaixo aparece “as mudanças não foram salvas”, com Salvar agora e ×, por 1 minuto. Se o ajuste pede confirmação, Salvar agora também pede. Valor inválido: o aviso diz qual é e não oferece salvar."),
                    String(localized: "Em Imagem e visão noturna, a foto da câmera fica no alto e mostra cores e espelhamento na hora, antes de salvar. Sem foto, aparece o desenho de sempre."),
                    String(localized: "Em janela estreita (menos de 980 pontos), a lista de equipamentos se recolhe; o botão dela a traz de volta no lugar das categorias."),
                    String(localized: "Rede e Wi-Fi: endereço, DNS e portas; o Wi-Fi procura redes e troca de rede com segurança, achando a câmera de novo depois."),
                    String(localized: "Alarmes: a voz que a câmera toca e em que horários, detecção de rosto e o alarme manual (disparar e parar pelo Mac, no NVR)."),
                    String(localized: "Preferências (⌘,) mostra uma seção por vez, na lista ao lado: Aparência, Arquivos, Gravação no Mac, Ao abrir o app, Captura automática, Alertas e Segundo plano."),
                    String(localized: "Ajustes dos alertas (em Eventos): notificações, sons e a IA."),
                ])
                Text("O VMS Next fala direto com os equipamentos na sua rede, sem nuvem e sem o SDK da fabricante. É um projeto independente, sem ligação com a Xiongmai.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(Space.xxl)
        }
        .frame(minWidth: 560, minHeight: 520)
    }

    private func section(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AppFont.heading)
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "circle.fill")
                    .labelStyle(BulletLabel())
            }
        }
    }
}

private struct BulletLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}
