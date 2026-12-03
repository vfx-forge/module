local process = require("@lune/process")
local harness = require("@tests/harness")

for _, name in process.args do
  require(`@tests/{name}.spec`)
end

process.exit(harness.run())
