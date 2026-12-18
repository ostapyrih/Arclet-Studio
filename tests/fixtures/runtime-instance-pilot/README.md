This fixture exercises the managed Runtime client using the disposable
Arclet-Network integration test and its synthetic server WASM. It is not a
Store title. Build the client with this checkout and matching patch SDK:

    ARCLET_BUILD_DIR=/tmp/arclet-instance-pilot python arclet_studio/sim_build.py /path/to/Arclet-SDK tests/fixtures/runtime-instance-pilot

Then set ARCLET_INSTANCE_STUDIO_DIR and ARCLET_INSTANCE_STUDIO_PILOT on the
Network runtime-instances test. The pilot opens two native simulators against
one local Network and authenticates disposable users. It validates prepared
and transferred sessions without writing production records.
