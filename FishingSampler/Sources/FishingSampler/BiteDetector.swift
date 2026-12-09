import Foundation

// Six Haar detail-band RMS values from 1.024–1.963 s of recording 6BBA at 48 kHz.
struct BiteDetector {
    private static let template = [0.00148936, 0.00250483, 0.00363546, 0.00468844, 0.00493627, 0.00388431]
    private static let referenceEnergy = template.reduce(0) { $0 + $1 * $1 }
    private var frame = [Float]()
    private var streak = 0

    mutating func consume(_ samples: UnsafeBufferPointer<Float>) -> Bool {
        for sample in samples {
            frame.append(sample)
            guard frame.count == 2048 else { continue }
            var width = frame.count
            var dot = 0.0
            var energy = 0.0
            for reference in Self.template {
                width /= 2
                var power = 0.0
                for i in 0..<width {
                    let a = frame[2*i], b = frame[2*i+1]
                    let difference = Double((a-b)*0.5)
                    power += difference * difference
                    frame[i] = (a+b)*0.5
                }
                let rms = sqrt(power / Double(width))
                dot += rms * reference
                energy += rms * rms
            }
            frame.removeAll(keepingCapacity: true)
            let matches = energy > Self.referenceEnergy * 0.25 &&
                dot > 0.985 * sqrt(Self.referenceEnergy * energy)
            streak = matches ? streak + 1 : 0
            if streak >= 4 { return true }
        }
        return false
    }
}
