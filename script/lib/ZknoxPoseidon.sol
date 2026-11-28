// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Vm} from "forge-std/Vm.sol";

/// Deterministic deployment of the ZKNOX-Poseidons hashers.
///
/// The init code is read from the pinned `lib/ZKNOX-Poseidons/artifacts/<name>.creation.hex`
/// (a 12-byte deployer followed by the runtime, independent of the local solc), and deployed
/// through the deterministic CREATE2 deployer with a zero salt. The address is therefore the same
/// on every chain and can be checked against the artifact. An existing deployment is reused.
library ZknoxPoseidon {
    Vm constant vm = Vm(address(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D));

    address constant CREATE2_DEPLOYER =
        0x4e59b44847b379578588920cA78FbF26c0B4956C;
    bytes32 constant SALT = bytes32(0);

    function initCode(string memory name) internal view returns (bytes memory) {
        string memory file = string.concat(
            "lib/ZKNOX-Poseidons/artifacts/",
            name,
            ".creation.hex"
        );
        return vm.parseBytes(vm.trim(vm.readFile(file)));
    }

    function predict(string memory name) internal view returns (address) {
        return
            vm.computeCreate2Address(
                SALT,
                keccak256(initCode(name)),
                CREATE2_DEPLOYER
            );
    }

    function deploy(
        string memory name,
        uint256 privateKey
    ) internal returns (address addr) {
        bytes memory code = initCode(name);
        addr = vm.computeCreate2Address(
            SALT,
            keccak256(code),
            CREATE2_DEPLOYER
        );
        if (addr.code.length != 0) return addr;

        vm.broadcast(privateKey);
        (bool ok, ) = CREATE2_DEPLOYER.call(abi.encodePacked(SALT, code));
        require(ok && addr.code.length != 0, "Poseidon deployment failed");
    }

    //? Ignore in forge coverage
    function test() public {}
}
