import DiskAtlasCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch model.screen {
                case .home:
                    VolumesHomeView(model: model)
                case .map:
                    VStack(spacing: 0) {
                        BreadcrumbBarView(model: model)

                        HSplitView {
                            SunburstCanvasView(model: model)
                                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                            SideListView(model: model)
                                .frame(minWidth: 270, idealWidth: 320, maxWidth: 420, maxHeight: .infinity)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Non-intrusive toast banner
            if let toast = model.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.toastMessage)
        .sheet(isPresented: $model.showingHiddenSpaceSheet) {
            HiddenSpaceSheet(model: model)
        }
        .preferredColorScheme(.dark)
    }
}
