/// Names for new consoles: scientists of electricity and computing (Hektro = hecto + electro).
/// ASCII only, because the name is passed to `claude -n`.
public enum NameAllocator {
    public static let pool = ["Volta", "Curie", "Bohr", "Pauli", "Dirac", "Gauss", "Euler", "Noether",
                              "Hopper", "Turing", "Kelvin", "Planck", "Faraday", "Maxwell", "Fermi", "Lovelace"]

    public static func next(existing: [String]) -> String {
        let taken = Set(existing)
        var suffix = 1
        while true {
            for base in pool {
                let candidate = suffix == 1 ? base : "\(base) \(suffix)"
                if !taken.contains(candidate) { return candidate }
            }
            suffix += 1
        }
    }
}
