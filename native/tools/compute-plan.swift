// Says where Core ML will run each operation of a model: swift tools/compute-plan.swift <model.mlpackage>...
// Exits non-zero when any operation that costs time is not placed on the Neural Engine.
import CoreML
import Foundation

func place(_ path: String) async throws -> Bool {
    let compiled = try await MLModel.compileModel(at: URL(fileURLWithPath: path))
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuAndNeuralEngine
    let plan = try await MLComputePlan.load(contentsOf: compiled, configuration: configuration)
    guard case let .program(program) = plan.modelStructure, let main = program.functions["main"] else { return false }
    var counts: [String: Int] = [:]
    var elsewhere: [String] = []
    func visit(_ block: MLModelStructure.Program.Block) {
        for operation in block.operations {
            operation.blocks.forEach(visit)
            guard let usage = plan.deviceUsage(for: operation) else { continue }
            let device = switch usage.preferred {
            case .neuralEngine: "Neural Engine"
            case .gpu: "GPU"
            case .cpu: "CPU"
            @unknown default: "unknown"
            }
            counts[device, default: 0] += 1
            let cost = plan.estimatedCost(of: operation)?.weight ?? 0
            if device != "Neural Engine", cost > 0 { elsewhere.append("\(operation.operatorName) (cost \(cost))") }
        }
    }
    visit(main.block)
    print("\(URL(fileURLWithPath: path).lastPathComponent): \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    elsewhere.forEach { print("  not on the Neural Engine: \($0)") }
    return elsewhere.isEmpty
}

var allPlaced = true
for path in CommandLine.arguments.dropFirst() {
    allPlaced = try await place(path) && allPlaced
}
exit(allPlaced ? 0 : 1)
