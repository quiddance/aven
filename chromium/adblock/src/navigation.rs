mod tests {
    use lorica_sdk::lorica;
    #[test]
    fn copy_clean_link_uses_the_pinned_lorica_catalog() {
        let swift = include_str!("../../../core/Sources/AvenCore/PageLink.swift");
        let (_, tail) = swift
            .split_once("static let protectedParameters = \"\"\"")
            .unwrap();
        let (catalog, _) = tail.split_once("\"\"\"").unwrap();
        assert!(
            catalog
                .split_ascii_whitespace()
                .eq(lorica::navigation::PROTECTED.split_ascii_whitespace())
        );
    }
}
