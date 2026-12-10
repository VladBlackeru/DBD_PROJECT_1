INSERT INTO processed.features (feature_code)
VALUES
    ('hasComments'),
    ('hasLineComments'),
    ('hasStrings'),
    ('hasPrintDebugging')
ON CONFLICT (feature_code) DO NOTHING;

INSERT INTO processed.link_types (link_type_code)
VALUES
    ('website'),
    ('reference')
ON CONFLICT (link_type_code) DO NOTHING;
