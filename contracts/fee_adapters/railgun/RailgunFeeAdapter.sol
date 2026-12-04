// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {
    PackedUserOperation
} from "@account-abstraction/contracts/interfaces/PackedUserOperation.sol";

import {PaymasterLib} from "../../libraries/PaymasterLib.sol";
import {IFeeAdapter} from "../../interfaces/IFeeAdapter.sol";
import {IRailgunSmartWallet} from "./interfaces/IRailgunSmartWallet.sol";
import {Transaction} from "./Globals.sol";
import {IPoseidonT3} from "ZKNOX-Poseidons/PoseidonT3.sol";
import {IPoseidonT4} from "ZKNOX-Poseidons/PoseidonT4.sol";

contract RailgunFeeAdapter is IFeeAdapter {
    struct AdapterData {
        bytes16 random;
        address asset;
        uint120 value;
        Transaction[] transactions;
    }

    // ----- ERRORS -----
    error MalformedAdapterData();
    error AdaptParamsAreNotSender(bytes32 adaptParams, bytes32 sender);
    error MissingFee(
        bytes32 master_public_key,
        bytes16 random,
        address asset,
        uint120 value
    );
    error RailgunTransactionFailed(bytes reason);
    error InvalidPoseidon(address poseidon);

    /// ----- IMMUTABLES -----
    IRailgunSmartWallet public immutable RAILGUN_SMART_WALLET;
    /// The MPK for the paymaster's zk-wallet.
    bytes32 immutable MASTER_PUBLIC_KEY;
    /// Poseidon hashers used to recompute the fee commitment: the circomlib BN254 instances
    /// (same digests as the circomlibjs bytecode linked by Railgun), deployed from the
    /// ZKNOX-Poseidons artifacts.
    IPoseidonT3 public immutable POSEIDON_T3;
    IPoseidonT4 public immutable POSEIDON_T4;

    /// circomlib test vectors: Poseidon(1, 2) and Poseidon(1, 2, 3).
    bytes32 constant POSEIDON_T3_VECTOR =
        0x115cc0f5e7d690413df64c6b9662e9cf2a3617f2743245519e19607a4417189a;
    bytes32 constant POSEIDON_T4_VECTOR =
        0x0e7732d89e6939c0ff03d5e58dab6302f3230e269dc5b968f725df34ab36d732;

    constructor(
        IRailgunSmartWallet _railgunSmartWallet,
        bytes32 _masterPublicKey,
        IPoseidonT3 _poseidonT3,
        IPoseidonT4 _poseidonT4
    ) {
        RAILGUN_SMART_WALLET = _railgunSmartWallet;
        MASTER_PUBLIC_KEY = _masterPublicKey;

        // Reject a wrong or swapped hasher at deployment.
        if (
            _poseidonT3.poseidon([bytes32(uint256(1)), bytes32(uint256(2))]) !=
            POSEIDON_T3_VECTOR
        ) revert InvalidPoseidon(address(_poseidonT3));
        if (
            _poseidonT4.poseidon(
                [bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3))]
            ) != POSEIDON_T4_VECTOR
        ) revert InvalidPoseidon(address(_poseidonT4));
        POSEIDON_T3 = _poseidonT3;
        POSEIDON_T4 = _poseidonT4;
    }

    function collectFee(
        PackedUserOperation calldata userOp
    )
        external
        returns (address feeToken, uint256 feePaid, address refundRecipient)
    {
        AdapterData memory d;
        try this.decodeAdapterData(userOp.paymasterAndData) returns (
            AdapterData memory decoded
        ) {
            d = decoded;
        } catch {
            revert MalformedAdapterData();
        }
        feeToken = d.asset;
        feePaid = d.value;
        // TODO: Add an optional refund recipient in the AdapterData struct
        refundRecipient = address(0);

        _verifyTransactions(userOp.sender, d);
        try RAILGUN_SMART_WALLET.transact(d.transactions) {} catch (
            bytes memory reason
        ) {
            revert RailgunTransactionFailed(reason);
        }
    }

    function decodeAdapterData(
        bytes calldata paymasterAndData
    ) external pure returns (AdapterData memory) {
        PaymasterLib.PaymasterData memory pd = PaymasterLib
            .decodePaymasterAndData(paymasterAndData);
        return abi.decode(pd.adapterData, (AdapterData));
    }

    /// Verifies the provided railgun transactions
    ///
    /// All transactions must have their boundParams.adaptParams set to the paymaster's address to
    /// prevent griefing attacks against users.
    ///
    /// At least one transaction must include a commitment matching the expected commitment for the fee transfer.
    function _verifyTransactions(
        address sender,
        AdapterData memory adapterData
    ) internal view {
        bytes32 expectedCommitment = _hashCommitment(
            MASTER_PUBLIC_KEY,
            adapterData.random,
            adapterData.asset,
            adapterData.value
        );

        bool commitmentFound = false;
        for (uint256 i = 0; i < adapterData.transactions.length; i++) {
            Transaction memory t = adapterData.transactions[i];
            if (t.boundParams.adaptParams != bytes32(uint256(uint160(sender))))
                revert AdaptParamsAreNotSender(
                    t.boundParams.adaptParams,
                    bytes32(uint256(uint160(sender)))
                );

            for (uint256 j = 0; j < t.commitments.length; j++) {
                if (t.commitments[j] == expectedCommitment) {
                    commitmentFound = true;
                }
            }
        }

        if (!commitmentFound)
            revert MissingFee(
                MASTER_PUBLIC_KEY,
                adapterData.random,
                adapterData.asset,
                adapterData.value
            );
    }

    /// Calculate the commitment hash for the fee transfer based on the MPK, random, asset, and value.
    ///
    /// Same result as `RAILGUN_SMART_WALLET.hashLeftRight` then `hashCommitment` on an ERC20
    /// preimage, whose token ID is the token address.
    function _hashCommitment(
        bytes32 master_public_key,
        bytes16 random,
        address asset,
        uint120 value
    ) internal view returns (bytes32) {
        bytes32 npk = POSEIDON_T3.poseidon(
            [master_public_key, bytes32(uint256(uint128(random)))]
        );

        return
            POSEIDON_T4.poseidon(
                [
                    npk,
                    bytes32(uint256(uint160(asset))),
                    bytes32(uint256(value))
                ]
            );
    }
}
