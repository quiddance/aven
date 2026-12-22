use aven_module_kit::{general_sections, GeneralSection, OPEN_SHORTCUTS};

general_sections![GeneralSection {
    id: c"legacy.general",
    title: c"Legacy",
    build: |_, theme| {
        let _ = theme.get();
    },
}];

#[test]
fn original_section_declarations_still_export_a_catalog() {
    assert_eq!(aven_module_count_v1(), 1);
    assert_eq!(aven_general_count_v1(), 1);
    let info = aven_module_info_v1(0);
    assert_eq!(info.capabilities, OPEN_SHORTCUTS);
    assert_eq!((info.first_section, info.section_count), (0, 1));
}
