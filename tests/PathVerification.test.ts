import { describe, expect, it, beforeEach } from "vitest";

// Interfaces for type safety
interface ClarityResponse<T> {
  ok: boolean;
  value: T | number | null;
}

interface VerificationData {
  yesVotes: number;
  noVotes: number;
  voters: string[];
  startBlock: number;
  verified: boolean;
  disputed: boolean;
}

interface DisputeData {
  initiator: string;
  reason: string;
  resolved: boolean;
  resolution: string;
}

interface ContractState {
  pathsVerification: Map<number, VerificationData>;
  disputes: Map<number, DisputeData>;
  userReputation: Map<string, number>;
  paused: boolean;
  admin: string;
}

// Mock contract implementation
class PathVerificationMock {
  private state: ContractState = {
    pathsVerification: new Map(),
    disputes: new Map(),
    userReputation: new Map(),
    paused: false,
    admin: "deployer",
  };

  private ERR_UNAUTHORIZED = 500;
  private ERR_ALREADY_VOTED = 501;
  private ERR_NOT_VALIDATOR = 502;
  private ERR_INVALID_PATH = 503;
  private ERR_VOTING_CLOSED = 504;
  private VOTE_THRESHOLD = 5;
  private VOTING_PERIOD = 144;
  private MIN_REPUTATION = 10;

  private currentBlock = 100; // Simulated block height

  // Simulate block advancement
  advanceBlock(blocks: number) {
    this.currentBlock += blocks;
  }

  isVerified(id: number): ClarityResponse<boolean> {
    const data = this.state.pathsVerification.get(id);
    return { ok: true, value: data ? data.verified : false };
  }

  getVoteDetails(id: number): ClarityResponse<VerificationData | null> {
    return { ok: true, value: this.state.pathsVerification.get(id) ?? null };
  }

  getDispute(id: number): ClarityResponse<DisputeData | null> {
    return { ok: true, value: this.state.disputes.get(id) ?? null };
  }

  getReputation(user: string): ClarityResponse<number> {
    return { ok: true, value: this.state.userReputation.get(user) ?? 0 };
  }

  pause(caller: string): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_UNAUTHORIZED };
    }
    this.state.paused = true;
    return { ok: true, value: true };
  }

  unpause(caller: string): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_UNAUTHORIZED };
    }
    this.state.paused = false;
    return { ok: true, value: true };
  }

  setReputation(caller: string, user: string, rep: number): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_UNAUTHORIZED };
    }
    this.state.userReputation.set(user, rep);
    return { ok: true, value: true };
  }

  // Initialize a path for testing
  initPath(id: number) {
    this.state.pathsVerification.set(id, {
      yesVotes: 0,
      noVotes: 0,
      voters: [],
      startBlock: this.currentBlock,
      verified: false,
      disputed: false,
    });
  }

  voteOnPath(caller: string, id: number, approve: boolean): ClarityResponse<boolean> {
    if (this.state.paused) {
      return { ok: false, value: 101 };
    }
    const rep = this.state.userReputation.get(caller) ?? 0;
    if (rep < this.MIN_REPUTATION) {
      return { ok: false, value: this.ERR_NOT_VALIDATOR };
    }
    const data = this.state.pathsVerification.get(id);
    if (!data) {
      return { ok: false, value: this.ERR_INVALID_PATH };
    }
    if (this.currentBlock >= data.startBlock + this.VOTING_PERIOD) {
      return { ok: false, value: this.ERR_VOTING_CLOSED };
    }
    if (data.voters.includes(caller)) {
      return { ok: false, value: this.ERR_ALREADY_VOTED };
    }
    const weight = Math.floor(rep / 10);
    const newYes = approve ? data.yesVotes + weight : data.yesVotes;
    const newNo = approve ? data.noVotes : data.noVotes + weight;
    const newVoters = [...data.voters, caller];
    this.state.pathsVerification.set(id, {
      ...data,
      yesVotes: newYes,
      noVotes: newNo,
      voters: newVoters,
    });
    let verified = data.verified;
    if (newYes >= this.VOTE_THRESHOLD) {
      verified = true;
      this.updateReputation(caller, 5);
    } else if (newNo > newYes) {
      this.updateReputation(caller, -2);
    }
    this.state.pathsVerification.set(id, {
      ...this.state.pathsVerification.get(id)!,
      verified,
    });
    return { ok: true, value: true };
  }

  private updateReputation(user: string, delta: number) {
    const current = this.state.userReputation.get(user) ?? 0;
    this.state.userReputation.set(user, Math.max(0, current + delta));
  }

  initiateDispute(caller: string, id: number, reason: string): ClarityResponse<boolean> {
    const rep = this.state.userReputation.get(caller) ?? 0;
    if (rep < this.MIN_REPUTATION) {
      return { ok: false, value: this.ERR_NOT_VALIDATOR };
    }
    const data = this.state.pathsVerification.get(id);
    if (!data) {
      return { ok: false, value: this.ERR_INVALID_PATH };
    }
    if (data.disputed) {
      return { ok: false, value: this.ERR_ALREADY_VOTED };
    }
    this.state.pathsVerification.set(id, { ...data, disputed: true });
    this.state.disputes.set(id, {
      initiator: caller,
      reason,
      resolved: false,
      resolution: "",
    });
    return { ok: true, value: true };
  }

  resolveDispute(caller: string, id: number, resolution: string, verified: boolean): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_UNAUTHORIZED };
    }
    const data = this.state.pathsVerification.get(id);
    if (!data) {
      return { ok: false, value: this.ERR_INVALID_PATH };
    }
    this.state.pathsVerification.set(id, { ...data, verified, disputed: false });
    const dispute = this.state.disputes.get(id);
    if (dispute) {
      this.state.disputes.set(id, { ...dispute, resolved: true, resolution });
    }
    return { ok: true, value: true };
  }
}

// Test setup
const accounts = {
  deployer: "deployer",
  validator1: "validator_1",
  validator2: "validator_2",
  user: "user_1",
};

describe("PathVerification Contract", () => {
  let contract: PathVerificationMock;

  beforeEach(() => {
    contract = new PathVerificationMock();
    contract.setReputation(accounts.deployer, accounts.validator1, 100);
    contract.setReputation(accounts.deployer, accounts.validator2, 50);
    contract.initPath(1);
  });

  it("should allow validators to vote and verify with threshold", () => {
    const vote1 = contract.voteOnPath(accounts.validator1, 1, true);
    expect(vote1).toEqual({ ok: true, value: true });
    expect(contract.getReputation(accounts.validator1)).toEqual({ ok: true, value: 105 }); // Updated to expect 105

    const vote2 = contract.voteOnPath(accounts.validator2, 1, true);
    expect(vote2).toEqual({ ok: true, value: true });

    const details = contract.getVoteDetails(1);
    expect(details).toEqual({
      ok: true,
      value: expect.objectContaining({
        yesVotes: 15, // 10 from v1 (100/10), 5 from v2 (50/10)
        verified: true,
      }),
    });
    expect(contract.isVerified(1)).toEqual({ ok: true, value: true });
    expect(contract.getReputation(accounts.validator2)).toEqual({ ok: true, value: 55 }); // +5
  });

  it("should penalize votes if no exceeds yes", () => {
    contract.voteOnPath(accounts.validator1, 1, false);
    contract.voteOnPath(accounts.validator2, 1, false);

    expect(contract.getReputation(accounts.validator1)).toEqual({ ok: true, value: 98 }); // -2
    expect(contract.getReputation(accounts.validator2)).toEqual({ ok: true, value: 48 });
    expect(contract.isVerified(1)).toEqual({ ok: true, value: false });
  });

  it("should prevent non-validators from voting", () => {
    const vote = contract.voteOnPath(accounts.user, 1, true);
    expect(vote).toEqual({ ok: false, value: 502 });
  });

  it("should prevent voting after period", () => {
    contract.advanceBlock(145);
    const vote = contract.voteOnPath(accounts.validator1, 1, true);
    expect(vote).toEqual({ ok: false, value: 504 });
  });

  it("should prevent duplicate votes", () => {
    contract.voteOnPath(accounts.validator1, 1, true);
    const duplicate = contract.voteOnPath(accounts.validator1, 1, true);
    expect(duplicate).toEqual({ ok: false, value: 501 });
  });

  it("should allow initiating and resolving disputes", () => {
    const initiate = contract.initiateDispute(accounts.validator1, 1, "Invalid path data");
    expect(initiate).toEqual({ ok: true, value: true });
    const details = contract.getVoteDetails(1);
    expect(details).toEqual({
      ok: true,
      value: expect.objectContaining({ disputed: true }),
    });

    const resolve = contract.resolveDispute(accounts.deployer, 1, "Dispute invalid", false);
    expect(resolve).toEqual({ ok: true, value: true });
    expect(contract.getVoteDetails(1)).toEqual({
      ok: true,
      value: expect.objectContaining({ disputed: false, verified: false }),
    });
    expect(contract.getDispute(1)).toEqual({
      ok: true,
      value: expect.objectContaining({ resolved: true, resolution: "Dispute invalid" }),
    });
  });

  it("should prevent non-admin from resolving disputes", () => {
    contract.initiateDispute(accounts.validator1, 1, "Test");
    const resolve = contract.resolveDispute(accounts.user, 1, "Invalid", false);
    expect(resolve).toEqual({ ok: false, value: 500 });
  });

  it("should pause and prevent voting", () => {
    contract.pause(accounts.deployer);
    const vote = contract.voteOnPath(accounts.validator1, 1, true);
    expect(vote).toEqual({ ok: false, value: 101 });
  });
});