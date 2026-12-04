// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {Deployments} from "./lib/Deployments.sol";
import {Chains} from "./lib/Chains.sol";
import {ZknoxPoseidon} from "./lib/ZknoxPoseidon.sol";

import {PrivacyPaymaster} from "../contracts/PrivacyPaymaster.sol";
import {
    RailgunFeeAdapter
} from "../contracts/fee_adapters/railgun/RailgunFeeAdapter.sol";
import {
    IRailgunSmartWallet
} from "../contracts/fee_adapters/railgun/interfaces/IRailgunSmartWallet.sol";
import {IPoseidonT3} from "ZKNOX-Poseidons/PoseidonT3.sol";
import {IPoseidonT4} from "ZKNOX-Poseidons/PoseidonT4.sol";

contract DeployRailgun is Script {
    function run() external {
        address paymasterAddr = Deployments.readAddress("paymaster", "address");
        address railgunSmartWalletAddr = Chains.readAddress(
            "protocols.railgun",
            "smart_wallet"
        );
        bytes32 masterPublicKey = Chains.readBytes32(
            "protocols.railgun",
            "master_public_key"
        );
        uint256 privateKey = vm.envUint("PRIVATE_KEY");

        address deployment = deploy(
            paymasterAddr,
            railgunSmartWalletAddr,
            masterPublicKey,
            privateKey
        );
        console.log("Deployed RailgunFeeAdapter at:", deployment);
        Deployments.writeAddress("railgun", "railgunAdapter", deployment);
    }

    function deploy(
        address paymasterAddr,
        address railgunSmartWalletAddr,
        bytes32 masterPublicKey,
        uint256 privateKey
    ) public returns (address) {
        PrivacyPaymaster paymaster = PrivacyPaymaster(payable(paymasterAddr));
        IRailgunSmartWallet railgunSmartWallet = IRailgunSmartWallet(
            railgunSmartWalletAddr
        );

        address poseidonT3 = ZknoxPoseidon.deploy("PoseidonT3", privateKey);
        address poseidonT4 = ZknoxPoseidon.deploy("PoseidonT4", privateKey);
        console.log("ZKNOX PoseidonT3 at:", poseidonT3);
        console.log("ZKNOX PoseidonT4 at:", poseidonT4);

        vm.broadcast(privateKey);
        RailgunFeeAdapter adapter = new RailgunFeeAdapter(
            railgunSmartWallet,
            masterPublicKey,
            IPoseidonT3(poseidonT3),
            IPoseidonT4(poseidonT4)
        );
        vm.broadcast(privateKey);
        paymaster.setApprovedAdapter(address(adapter), true);
        return address(adapter);
    }
}
