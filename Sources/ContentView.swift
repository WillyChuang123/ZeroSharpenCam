import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var cam = CameraEngine()

    @State private var focusPoint: CGPoint?
    @State private var showFocusBox = false
    @State private var dragStartEV: Float?
    @State private var isAdjustingEV = false

    private let haptic = UIImpactFeedbackGenerator(style: .medium)

    var body: some View {
        ZStack {
            // 1. Metal 即時 LUT 觀景窗 + 手勢區
            GeometryReader { geo in
                MetalCameraView(renderer: cam.renderer)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let normalized = CGPoint(
                            x: location.x / geo.size.width,
                            y: location.y / geo.size.height
                        )
                        cam.focus(at: normalized)
                        triggerFocusAnimation(at: location)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 15)
                            .onChanged { value in
                                if dragStartEV == nil {
                                    dragStartEV = cam.evBias
                                    isAdjustingEV = true
                                }
                                let delta = -Float(value.translation.height) / 140.0
                                cam.setExposureBias((dragStartEV ?? 0) + delta)
                            }
                            .onEnded { _ in
                                dragStartEV = nil
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                    isAdjustingEV = false
                                }
                            }
                    )

                // 對焦框動畫
                if showFocusBox, let pt = focusPoint {
                    Rectangle()
                        .stroke(Color.yellow, lineWidth: 1.5)
                        .frame(width: 72, height: 72)
                        .position(pt)
                        .transition(.scale(scale: 1.25).combined(with: .opacity))
                }
            }
            .ignoresSafeArea()

            // 2. 上下操作介面
            VStack {
                // 頂部狀態與 EV 指示器
                HStack(spacing: 8) {
                    Text(cam.statusText)
                        .font(.caption).bold()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.6))
                        .foregroundColor(.white)
                        .clipShape(Capsule())

                    if abs(cam.evBias) > 0.05 || isAdjustingEV {
                        Button(action: { cam.setExposureBias(0.0) }) {
                            Text(String(format: "EV %+.1f", cam.evBias))
                                .font(.caption.monospacedDigit()).bold()
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.yellow.opacity(0.9))
                                .foregroundColor(.black)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.top, 12)

                Spacer()

                // 鏡頭切換膠囊 (0.5x / 1x)
                if cam.hasUltraWide {
                    HStack(spacing: 8) {
                        ForEach(CameraLens.allCases) { lens in
                            Button(action: { cam.switchLens(to: lens) }) {
                                Text(lens.rawValue)
                                    .font(.caption.bold())
                                    .frame(width: 38, height: 38)
                                    .background(cam.currentLens == lens ? Color.yellow : Color.black.opacity(0.55))
                                    .foregroundColor(cam.currentLens == lens ? .black : .white)
                                    .clipShape(Circle())
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }

                // 多組 .cube 濾鏡橫向切換器
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        LUTChip(title: "原圖", isSelected: cam.selectedLUT == nil) {
                            cam.selectedLUT = nil
                        }
                        ForEach(cam.availableLUTs) { lut in
                            LUTChip(title: lut.name, isSelected: cam.selectedLUT == lut) {
                                cam.selectedLUT = lut
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 18)

                // 快門按鈕
                Button(action: {
                    haptic.impactOccurred()
                    cam.capturePureRaw()
                }) {
                    Circle()
                        .strokeBorder(.white, lineWidth: 4)
                        .background(
                            Circle()
                                .fill(cam.isCapturing ? .gray : .white.opacity(0.9))
                                .padding(6)
                        )
                        .frame(width: 76, height: 76)
                }
                .disabled(cam.isCapturing)
                .padding(.bottom, 28)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func triggerFocusAnimation(at point: CGPoint) {
        focusPoint = point
        withAnimation(.easeOut(duration: 0.15)) {
            showFocusBox = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            withAnimation(.easeOut(duration: 0.25)) {
                showFocusBox = false
            }
        }
    }
}

private struct LUTChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.bold())
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(isSelected ? Color.white : Color.black.opacity(0.55))
                .foregroundColor(isSelected ? .black : .white)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(Color.white.opacity(isSelected ? 0 : 0.25), lineWidth: 1)
                )
        }
    }
}
