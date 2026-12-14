require "schematist"

class PostTranslations::Schema < Schematist::Schema
  string :rewritten, min_length: 1
end
