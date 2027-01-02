import SwiftUI

/// "Formato de download…", no ⋯ das Gravações: vale para os próximos vídeos.
struct DownloadFormatSheet: View {
    @Binding var format: DownloadFormat
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Formato de download").font(AppFont.heading)
            Picker("Formato de download", selection: $format) {
                option(Text(verbatim: "MP4"), Text("Abre em qualquer programa. A imagem é a mesma do equipamento, sem recomprimir."))
                    .tag(DownloadFormat.mp4)
                option(Text("Original (H.264/H.265)"),
                       Text("O arquivo como o equipamento manda, em .h264 ou .h265. Nem todo programa abre; o VMS Next Player abre."))
                    .tag(DownloadFormat.original)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            Text("Vale para os próximos vídeos. Quem já está na fila segue no formato em que entrou, e as fotos não mudam.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Concluir") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 420)
    }

    private func option(_ title: Text, _ detail: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title
            detail.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, Space.xs)
    }
}
