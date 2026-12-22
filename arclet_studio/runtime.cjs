// Private line protocol. Only SDK-compiled WebAssembly runs here, with no imports.
const fs = require("node:fs");
const readline = require("node:readline");
const code = fs.readFileSync(process.argv[2]);
const moduleCode = new WebAssembly.Module(code);
if (WebAssembly.Module.imports(moduleCode).length) process.exit(1);
const instances = new Map();

function instantiate() {
  const api = new WebAssembly.Instance(moduleCode, {}).exports;
  const offset = api.arc_buffer();
  if (typeof api.arc_event !== "function" || offset < 0 ||
      offset + 230 > api.memory.buffer.byteLength) throw Error();
  return {api, offset};
}

function execute({id, name, args, data, profile}) {
  if (name === "drop") {
    instances.delete(id);
    return [1, ""];
  }
  if (name === "start") {
    instances.set(id, instantiate());
    return [1, ""];
  }
  const vm = instances.get(id);
  const {api} = vm;
  if (name === "cloud.open") {
    // The mailbox for Database and Files, when the server code includes them.
    if (!api.arc_cloud_rpc) return [null, ""];
    vm.cloud = api.arc_cloud_buffer();
    vm.size = api.arc_cloud_size();
    return [vm.size, ""];
  }
  if (!api[name]) return [null, ""];
  const cloud = name === "arc_cloud_rpc";
  const offset = cloud ? vm.cloud : vm.offset;
  const bytes = () => Buffer.from(api.memory.buffer, offset, cloud ? vm.size : 230);
  bytes().set(Buffer.from(data, "hex"));
  if (name === "arc_accept" || name === "arc_transfer") args[0] = BigInt(args[0]);
  const cpu = profile && process.cpuUsage();
  const start = profile && process.hrtime.bigint();
  const result = api[name](...args);
  let sample = null;
  if (profile) {
    const elapsed = process.hrtime.bigint() - start;
    const cost = process.cpuUsage(cpu);
    sample = {serverUs: Number(elapsed / 1000n), cpuUs: cost.user + cost.system,
              memoryBytes: api.memory.buffer.byteLength};
  }
  if (!Number.isInteger(result)) throw Error();
  // A negative result of the mailbox is the answer of a call: -1 - its length.
  const length = name === "arc_event" ? result & 255 : cloud && result < 0 ? -1 - result : result;
  return [result, bytes().subarray(0, Math.max(0, length)).toString("hex"), sample];
}

console.log(JSON.stringify(["ready", Object.keys(new WebAssembly.Instance(moduleCode, {}).exports)]));
readline.createInterface({input: process.stdin}).on("line", line => {
  try {
    console.log(JSON.stringify(execute(JSON.parse(line))));
  } catch {
    console.log("null");
  }
});
