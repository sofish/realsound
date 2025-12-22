import SwiftUI

struct CustomSlider: View {
  @Binding var value: Double
  let range: ClosedRange<Double>
  let step: Double
  let onValueChanged: (Double) -> Void

  @State private var isDragging = false

  var body: some View {
    GeometryReader { geometry in
      ZStack(alignment: .leading) {
        // 背景轨道
        RoundedRectangle(cornerRadius: 2)
          .fill(Color.gray.opacity(0.3))
          .frame(height: 4)

        // 进度轨道（蓝色）
        RoundedRectangle(cornerRadius: 2)
          .fill(Color.blue)
          .frame(
            width: geometry.size.width * CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)),
            height: 4
          )

        // 拖动手柄（圆形）
        Circle()
          .fill(Color.white)
          .frame(width: 14, height: 14)
          .shadow(color: Color.black.opacity(0.3), radius: 2, x: 0, y: 1)
          .offset(
            x: geometry.size.width * CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) - 7,
            y: 0
          )
      }
      .frame(height: 18)
      .contentShape(Rectangle())
      .gesture(
        DragGesture()
          .onChanged { gesture in
            isDragging = true
            let newValue = updateValue(from: gesture.location.x, in: geometry.size.width)
            value = newValue
            onValueChanged(newValue)
          }
          .onEnded { _ in
            isDragging = false
          }
      )
    }
    .frame(height: 18)
  }

  private func updateValue(from x: CGFloat, in width: CGFloat) -> Double {
    let percent = Double(max(0, min(x / width, 1)))
    let rangeDifference = range.upperBound - range.lowerBound
    var newValue = range.lowerBound + percent * rangeDifference

    // 应用 step
    if step > 0 {
      newValue = (newValue / step).rounded() * step
    }

    // 确保在范围内
    newValue = max(range.lowerBound, min(range.upperBound, newValue))

    return newValue
  }
}

#Preview {
  @Previewable @State var value: Double = 50
  return VStack {
    Text("Volume: \(Int(value))%")
    CustomSlider(value: $value, range: 0...100, step: 1) { newValue in
      print("Volume: \(newValue)")
    }
    .frame(height: 18)
    .padding()
  }
}
